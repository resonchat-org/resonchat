// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart' as mx;
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/domain/presence/contact_presence.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

ContactPresence? _matrixPresence(mx.CachedPresence? p) {
  if (p == null) return null;
  return ContactPresence(
    show: switch (p.presence) {
      mx.PresenceType.online => PresenceShow.online,
      mx.PresenceType.unavailable => PresenceShow.away,
      mx.PresenceType.offline => null,
    },
    status: p.statusMsg,
    idleSince: p.currentlyActive == true ? null : p.lastActiveTimestamp,
  );
}

/// Resolve the current DM peer or a fixed room member from sync and cache.
Stream<ContactPresence?> watchMatrixPresence(
  MatrixSession session,
  String roomId,
) => _watchPresence(session, () {
  final room = session.room(roomId);
  if (room == null) return null;
  final peer = room.directChatMatrixID;
  return peer != null && isMatrixDirectPeer(room, peer) ? peer : null;
});

Stream<ContactPresence?> watchMatrixMemberPresence(
  MatrixSession session,
  String userId,
) {
  final id = mx.UserId(userId);
  return _watchPresence(session, () => id);
}

Stream<ContactPresence?> _watchPresence(
  MatrixSession session,
  mx.UserId? Function() resolveUser,
) => Stream.multi((out) {
  String? peer;
  var revision = 0;
  void resolvePeer() {
    final id = resolveUser();
    final next = session.blocks.contains(id) ? null : id;
    if (revision != 0 && peer == next) return;
    peer = next;
    final read = ++revision;
    out.add(null);
    if (next == null) return;
    // A sync, block or change of DM peer supersedes this cache read.
    session.client.database
        .getPresence(next)
        .then(
          (cached) {
            if (read == revision) out.add(_matrixPresence(cached));
          },
          onError: (Object error, StackTrace stack) {
            if (read == revision) out.addError(error, stack);
          },
        );
  }

  final presence = session.client.onPresenceChanged.stream.listen((event) {
    if (event.userid != peer || session.blocks.contains(peer)) return;
    revision++;
    out.add(_matrixPresence(event));
  });
  final rooms = session.roomChanges.listen(
    (_) => resolvePeer(),
    onDone: out.close,
  );
  out.onCancel = () async {
    revision++;
    await Future.wait([presence.cancel(), rooms.cancel()]);
  };
  resolvePeer();
});
