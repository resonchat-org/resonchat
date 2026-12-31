// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';

class PinsDao extends DatabaseAccessor<AccountDatabase> {
  PinsDao(super.db);

  /// Pins a message, or unpins it when already pinned.
  Future<void> togglePinned(
    String chatJid,
    String stanzaId,
  ) => transaction(() async {
    if (chatJid.trim().isEmpty || stanzaId.trim().isEmpty) return;
    final removed = await unpin(chatJid, stanzaId);
    if (removed != 0) return;
    // A monotonic counter rather than the clock, for the reason on the column:
    // two pins inside one second must still have a defined order.
    // The expression is what gets read, not the column: with `max()` the result
    // set carries the aggregate, not a plain column.
    final highestExpr = attachedDatabase.pinnedMessages.sequence.max();
    final highest =
        await (selectOnly(attachedDatabase.pinnedMessages)
              ..addColumns([highestExpr])
              ..where(attachedDatabase.pinnedMessages.chatJid.equals(chatJid)))
            .getSingle();
    final next = (highest.read(highestExpr) ?? 0) + 1;
    await into(attachedDatabase.pinnedMessages).insert(
      PinnedMessagesCompanion.insert(
        chatJid: chatJid,
        stanzaId: stanzaId,
        sequence: Value(next),
      ),
    );
  });

  /// Idempotently pins or unpins a message, revalidating its exact local row.
  ///
  /// The pin table is keyed by event id, so a menu-time check can go stale:
  /// a peer can add a colliding id, or the row can be retracted, replaced or
  /// deleted while the menu is open. The write transaction checks again that
  /// [stanzaId] uniquely resolves to [rowId] in [chatJid] and that the row is
  /// not retracted. Returns true only when the stored pin state changed.
  /// Historical/ambiguous pins are removed explicitly through [unpin].
  Future<bool> setMessagePinned({
    required String chatJid,
    required int rowId,
    required String stanzaId,
    required bool pinned,
  }) => transaction(() async {
    if (chatJid.trim().isEmpty || stanzaId.trim().isEmpty || rowId <= 0) {
      return false;
    }
    final rows =
        await (select(attachedDatabase.messages)
              ..where(
                (m) => m.chatJid.equals(chatJid) & m.stanzaId.equals(stanzaId),
              )
              ..limit(2))
            .get();
    if (rows.length != 1) return false;
    final target = rows.single;
    if (target.id != rowId || target.retracted) return false;
    if (!pinned) return await unpin(chatJid, stanzaId) > 0;
    if (await isPinned(chatJid, stanzaId)) return false;
    final highestExpr = attachedDatabase.pinnedMessages.sequence.max();
    final highest =
        await (selectOnly(attachedDatabase.pinnedMessages)
              ..addColumns([highestExpr])
              ..where(attachedDatabase.pinnedMessages.chatJid.equals(chatJid)))
            .getSingle();
    final next = (highest.read(highestExpr) ?? 0) + 1;
    await into(attachedDatabase.pinnedMessages).insert(
      PinnedMessagesCompanion.insert(
        chatJid: chatJid,
        stanzaId: stanzaId,
        sequence: Value(next),
      ),
    );
    return true;
  });

  Future<bool> isPinned(String chatJid, String stanzaId) async =>
      (await (select(attachedDatabase.pinnedMessages)..where(
            (p) => p.chatJid.equals(chatJid) & p.stanzaId.equals(stanzaId),
          ))
          .getSingleOrNull()) !=
      null;

  /// Removing an already removed pin must never create it again.
  Future<int> unpin(String chatJid, String stanzaId) =>
      (delete(attachedDatabase.pinnedMessages)..where(
            (p) => p.chatJid.equals(chatJid) & p.stanzaId.equals(stanzaId),
          ))
          .go();

  /// Pinned messages in [chatJid], most recently pinned first.
  Stream<List<String>> watchPinned(String chatJid) =>
      (select(attachedDatabase.pinnedMessages)
            ..where((p) => p.chatJid.equals(chatJid))
            ..orderBy([
              (p) => OrderingTerm.desc(p.sequence),
              (p) => OrderingTerm.desc(p.pinnedAt),
              (p) => OrderingTerm.desc(p.stanzaId),
            ]))
          .watch()
          .map((rows) => rows.map((r) => r.stanzaId).toList());
}
