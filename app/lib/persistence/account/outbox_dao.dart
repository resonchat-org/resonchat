// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';

class OutboxDao extends DatabaseAccessor<AccountDatabase> {
  OutboxDao(super.db);
  $OutgoingJobsTable get _jobs => attachedDatabase.outgoingJobs;

  Future<Uint8List?> queuedFile(String id, String token) async =>
      (await customSelect(
        'SELECT data FROM queued_files WHERE conversation=? AND token=?',
        variables: [Variable.withString(id), Variable.withString(token)],
      ).getSingleOrNull())?.read<Uint8List>('data');

  Future<void> clearOutbox(String id) async {
    await (delete(_jobs)..where((j) => j.conversation.equals(id))).go();
  }

  SimpleSelectStatement<$OutgoingJobsTable, OutgoingJob> _pending(String? id) {
    final query = select(_jobs)..where((j) => j.scheduledAt.isNull());
    if (id != null) query.where((j) => j.conversation.equals(id));
    return query..orderBy([(j) => OrderingTerm.asc(j.position)]);
  }

  Future<bool> hasPending(String id) async =>
      await (selectOnly(_jobs)
            ..addColumns([_jobs.position])
            ..where(
              _jobs.conversation.equals(id) &
                  _jobs.scheduledAt.isNull() &
                  _jobs.review.equals(false),
            )
            ..limit(1))
          .getSingleOrNull() !=
      null;

  Stream<OutgoingJob?> watchLastPending(String id) =>
      (select(_jobs)
            ..where(
              (j) =>
                  j.scheduledAt.isNull() &
                  j.conversation.equals(id) &
                  j.review.equals(false),
            )
            ..orderBy([(j) => OrderingTerm.desc(j.position)])
            ..limit(1))
          .watchSingleOrNull();

  Future<List<OutgoingJob>> pending(String? id) =>
      (_pending(id)..where((j) => j.review.equals(false))).get();

  // A failed submission remains visible and keeps its attachment, but is
  // never picked up by background replay or allowed to block later messages.
  Future<void> failPending(OutgoingJob job) => transaction(() async {
    if (job.scheduledAt != null || !await isCurrent(job)) return;
    await (update(_jobs)..where((j) => j.position.equals(job.position))).write(
      const OutgoingJobsCompanion(review: Value(true)),
    );
  });

  Future<OutgoingJob?> failed(String id, String token) =>
      (_pending(id)
            ..where((j) => j.token.equals(token) & j.review.equals(true)))
          .getSingleOrNull();

  Future<void> discardFailed(String id, String token) async {
    await (delete(_jobs)..where(
          (j) =>
              j.conversation.equals(id) &
              j.token.equals(token) &
              j.scheduledAt.isNull() &
              j.review.equals(true),
        ))
        .go();
  }

  Future<bool> resubmit(OutgoingJob failed, OutgoingJob replacement) =>
      transaction(() async {
        if (failed.scheduledAt != null ||
            !failed.review ||
            failed.token != replacement.token ||
            failed.conversation != replacement.conversation ||
            failed.pm != replacement.pm ||
            failed.track != replacement.track ||
            !await isCurrent(failed)) {
          return false;
        }
        await (update(
          _jobs,
        )..where((j) => j.position.equals(failed.position))).write(
          OutgoingJobsCompanion(
            review: const Value(false),
            peer: Value(replacement.peer),
          ),
        );
        return true;
      });
  Stream<List<OutgoingJob>> watchPending(String id) => _pending(id).watch();

  SimpleSelectStatement<$OutgoingJobsTable, OutgoingJob> _scheduled() =>
      select(_jobs)
        ..where((j) => j.scheduledAt.isNotNull())
        ..orderBy([
          (j) => OrderingTerm.asc(j.scheduledAt),
          (j) => OrderingTerm.asc(j.position),
        ]);

  Future<List<OutgoingJob>> activeSchedules() =>
      (_scheduled()..where((j) => j.review.equals(false))).get();

  Stream<List<OutgoingJob>> watchScheduledMessages() =>
      (_scheduled()..where((j) => j.committed.equals(false))).watch();

  Future<bool> isCurrent(OutgoingJob job) async =>
      await (select(
        _jobs,
      )..where((j) => j.position.equals(job.position))).getSingleOrNull() ==
      job;

  Future<void> _insert(OutgoingJob job) async {
    if (job.token.isEmpty ||
        job.conversation.trim().isEmpty ||
        (job.replyId == null) != (job.replyBody == null) ||
        (job.replyId == null) != (job.replyAuthor == null) ||
        (job.sticker != null && !job.hasFile)) {
      throw StateError('Invalid outgoing job');
    }
    await into(_jobs).insert(
      job
          .toCompanion(false)
          .copyWith(
            position: const Value.absent(),
            queuedAt: Value(
              job.queuedAt == 0
                  ? DateTime.now().millisecondsSinceEpoch
                  : job.queuedAt,
            ),
          ),
    );
  }

  Future<void> enqueue(
    OutgoingJob job, {
    List<int>? bytes,
    String? submittedDraft,
  }) => transaction(() async {
    if (job.scheduledAt != null || job.hasFile != (bytes != null)) {
      throw StateError('Invalid pending job');
    }
    if (bytes != null) {
      await customStatement(
        'INSERT INTO queued_files(conversation,token,data) VALUES (?,?,?)',
        [job.conversation, job.token, Uint8List.fromList(bytes)],
      );
    }
    await _insert(job);
    if (submittedDraft != null) {
      await attachedDatabase.draftsDao.clearSentDraft(
        job.conversation,
        submittedDraft,
        route: job.pm == publicRoomRoute ? null : job.pm,
      );
    }
  });

  /// Called inside the protocol echo transaction. A recurring schedule
  /// still owns its next occurrence, but this token must never fire again.
  Future<void> handoff(String id, String token, {OutgoingJob? expected}) async {
    if (expected != null &&
        (expected.conversation != id ||
            expected.token != token ||
            expected.committed ||
            !await isCurrent(expected))) {
      throw StateError('Outgoing job changed before handoff');
    }
    if (expected?.scheduledAt != null && !expected!.review) {
      await (update(_jobs)..where((j) => j.position.equals(expected.position)))
          .write(const OutgoingJobsCompanion(committed: Value(true)));
    } else {
      await (delete(_jobs)..where(
            (j) =>
                j.conversation.equals(id) &
                j.token.equals(token) &
                (j.scheduledAt.isNull() | j.review.equals(true)),
          ))
          .go();
    }
  }

  Future<void> remove(String id, String token) async {
    await (delete(_jobs)..where(
          (j) =>
              j.conversation.equals(id) &
              j.token.equals(token) &
              j.scheduledAt.isNull(),
        ))
        .go();
  }

  Future<void> replaceScheduled(
    String chat,
    OutgoingJob? old,
    List<OutgoingJob> replacements, {
    required bool allowCleared,
  }) => transaction(() async {
    if (old != null) {
      final removed =
          await (delete(_jobs)..where(
                (j) =>
                    j.conversation.equals(chat) &
                    j.position.equals(old.position) &
                    j.token.equals(old.token) &
                    j.scheduledAt.isNotNull(),
              ))
              .go();
      // History may have been cleared while the transport was sending.
      if (removed == 0) {
        if (allowCleared) return;
        throw StateError('Scheduled message changed');
      }
    }
    for (final job in replacements) {
      if (job.conversation != chat || job.scheduledAt == null || job.hasFile) {
        throw StateError('Invalid scheduled job');
      }
      await _insert(job);
    }
  });
}

OutgoingJob outgoingJob(
  String conversation,
  String token,
  String body, {
  String language = '',
  String thread = '',
  String parent = '',
  String? replyId,
  String? replyAuthor,
  String? replyBody,
  String? pm,
  String? peer,
  String? mime,
  String? sticker,
  bool hasFile = false,
}) => OutgoingJob(
  position: 0,
  queuedAt: 0,
  committed: false,
  conversation: conversation,
  token: token,
  body: body,
  language: language,
  thread: thread,
  parent: parent,
  replyId: replyId,
  replyAuthor: replyAuthor,
  replyBody: replyBody,
  isGroup: false,
  pm: pm,
  peer: peer,
  hasFile: hasFile,
  mime: mime,
  sticker: sticker,
  review: false,
);
