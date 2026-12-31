// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Apply inbound peertrans: crypto gates, trust filter, candidate store, winner.

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';

/// Whether the parent message's encryption class allows this peertrans.
bool peertransCryptoAllowsMerge({
  required String? parentEncMode,
  required Track? peertransTrack,
}) {
  final parent = EncModeToken.parse(parentEncMode ?? EncModeToken.none.wire);
  final parentTrack = parent.track;

  // OMEMO parents: never merge.
  if (parentTrack == Track.omemo) return false;

  final child = peertransTrack ?? Track.none;

  if (parentTrack == Track.none) {
    return child == Track.none;
  }
  if (parentTrack == Track.pqOmemo) {
    return child == Track.pqOmemo;
  }
  return false;
}

/// Supplements and edits share the same affiliation and encryption policy.
Future<void> applyInboundPeerTrans({
  required AccountDatabase db,
  required String chatJid,
  required InboundMessage msg,
  required PeerTransData data,
  required String? senderAffiliation,
}) => db.transaction(() async {
  final editing = msg.corrects != null;
  final supplementId = (msg.corrects ?? msg.storageId).trim();
  if (supplementId.isEmpty ||
      data.bodies.isEmpty ||
      msg.encryptionError != null) {
    return;
  }
  if (await db.translationsDao.peertransAdminsOnly() &&
      !peertransSenderIsAdmin(senderAffiliation)) {
    return;
  }

  final sender = msg.type == 'groupchat' && msg.from.resource.isNotEmpty
      ? msg.from.resource
      : msg.from.toBare().toString();
  final stamp = msg.archiveTimestamp ?? DateTime.now();
  final parent = await db.messagesDao.messageAddressedInChat(
    chatJid,
    data.parentId,
  );
  if (parent == null) {
    if (editing || (msg.track ?? Track.none) != Track.none) return;
    for (final body in data.bodies) {
      await db.translationsDao.storePendingPeerTrans(
        chatJid: chatJid,
        parentId: data.parentId,
        lang: body.lang,
        body: body.text,
        priority: data.priority,
        sender: sender,
        supplementId: supplementId,
        timestamp: stamp,
      );
    }
    return;
  }
  if (parent.retracted ||
      (parent.editedAt?.isAfter(stamp) ?? false) ||
      !peertransCryptoAllowsMerge(
        parentEncMode: parent.encMode,
        peertransTrack: msg.track,
      )) {
    return;
  }
  for (final body in data.bodies) {
    await _acceptCandidate(
      db: db,
      chatJid: chatJid,
      parentId: data.parentId,
      lang: body.lang,
      body: body.text,
      sourceLang: body.sourceLang ?? '',
      engine: body.engine ?? 'peertrans',
      priority: data.priority,
      sender: sender,
      supplementId: supplementId,
      timestamp: stamp,
      editing: editing,
    );
  }
});

/// Flush buffered peertrans once [parentId] is stored.
///
/// Only plaintext parents accept flushed (plaintext) pending rows.
Future<void> flushPendingPeerTrans({
  required AccountDatabase db,
  required String chatJid,
  required String parentId,
}) async {
  final pending = await db.translationsDao.takePendingPeerTransForParent(
    chatJid: chatJid,
    parentId: parentId,
  );
  if (pending.isEmpty) return;
  final parent = await db.messagesDao.messageAddressedInChat(chatJid, parentId);
  if (parent == null ||
      parent.retracted ||
      EncModeToken.parse(parent.encMode).track != Track.none) {
    return;
  }
  for (final row in pending) {
    if (parent.editedAt?.isAfter(row.timestamp) ?? false) continue;
    await _acceptCandidate(
      db: db,
      chatJid: chatJid,
      parentId: row.parentId,
      lang: row.lang,
      body: row.body,
      sourceLang: '',
      engine: 'peertrans',
      priority: row.priority,
      sender: row.sender,
      supplementId: row.supplementId,
      timestamp: row.timestamp,
    );
  }
}

Future<void> _acceptCandidate({
  required AccountDatabase db,
  required String chatJid,
  required String parentId,
  required String lang,
  required String body,
  required String sourceLang,
  required String engine,
  required int priority,
  required String sender,
  required String supplementId,
  required DateTime timestamp,
  bool editing = false,
}) async {
  if (lang.isEmpty || body.trim().isEmpty) return;
  final existing = await db.translationsDao.peerTransBySupplementId(
    chatJid,
    supplementId,
    lang,
  );
  if (editing) {
    if (existing == null ||
        existing.sender != sender ||
        existing.parentId != parentId ||
        existing.timestamp.isAfter(timestamp)) {
      return;
    }
  } else if (existing != null) {
    return;
  }
  final prior = await db.translationsDao.peerTransCandidatesForSender(
    chatJid: chatJid,
    parentId: parentId,
    lang: lang,
    sender: sender,
  );
  // A correction updates only its own language within the supplement.
  final other = prior.where((c) => c.supplementId != supplementId).toList();
  if (other.isNotEmpty) {
    final earliest = other.reduce(
      (a, b) => a.timestamp.isBefore(b.timestamp) ? a : b,
    );
    if (timestamp.isAfter(earliest.timestamp) ||
        (timestamp.isAtSameMomentAs(earliest.timestamp) &&
            supplementId.compareTo(earliest.supplementId) > 0)) {
      return;
    }
  }

  final all = await db.translationsDao.upsertPeerTransCandidate(
    chatJid: chatJid,
    parentId: parentId,
    lang: lang,
    body: body,
    priority: priority,
    sender: sender,
    supplementId: supplementId,
    timestamp: timestamp,
  );

  // Same-sender filter for ranking: only earliest per sender.
  final bySender = <String, PeerTransCandidate>{};
  for (final c in all) {
    final prev = bySender[c.sender];
    if (prev == null ||
        c.timestamp.isBefore(prev.timestamp) ||
        (c.timestamp.isAtSameMomentAs(prev.timestamp) &&
            c.supplementId.compareTo(prev.supplementId) < 0)) {
      bySender[c.sender] = c;
    }
  }
  final ranked = [
    for (final c in bySender.values)
      PeerTransRanked(
        priority: c.priority,
        sender: c.sender,
        supplementId: c.supplementId,
        timestamp: c.timestamp,
        body: c.body,
      ),
  ];
  final winner = selectPeerTransWinner(ranked);
  await db.translationsDao.applyPeerTransWinner(
    chatJid: chatJid,
    parentId: parentId,
    lang: lang,
    body: winner?.body,
    sourceLang: sourceLang,
    engine: engine.isEmpty ? 'peertrans' : engine,
    by: winner == null ? '' : peertransSourceLabel(winner.sender),
  );
}
