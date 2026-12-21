// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';

/// m.direct is a local label. A lazy-loaded roster alone cannot prove
/// that a room still contains just the original two participants.
bool isMatrixDirectPeer(mx.Room room, String peer) {
  if (room.membership != mx.Membership.join ||
      room.isSpace ||
      room.directChatMatrixID != peer ||
      room.summary.mJoinedMemberCount != 2 ||
      room.summary.mInvitedMemberCount != 0) {
    return false;
  }
  final membership = room.getState(mx.EventTypes.RoomMember, peer);
  if (membership != null && membership.content['membership'] != 'join') {
    return false;
  }
  final self = room.client.userID;
  return room
      .getParticipants([mx.Membership.join, mx.Membership.invite])
      .every((user) => user.id == self || user.id == peer);
}

/// SDK-generated room names need the same locale as the inbox.
class _RoomLabels extends mx.MatrixDefaultLocalizations {
  const _RoomLabels(this.l10n);
  final AppLocalizations l10n;

  @override
  String get emptyChat => l10n.matrixEmptyChat;
  @override
  String get unknownUser => l10n.matrixUnknownUser;
  @override
  String groupWith(String displayname) => l10n.matrixRoomWith(displayname);
  @override
  String invitedBy(String senderName) =>
      l10n.roomInvitationSubtitle(senderName);
  @override
  String wasDirectChatDisplayName(String oldDisplayName) =>
      l10n.matrixFormerChat(oldDisplayName);
}

class MatrixRooms {
  MatrixRooms(this.session);
  final MatrixSession session;
  mx.Client get client => session.client;
  _RoomLabels? _labels;

  void setLocalizations(AppLocalizations l10n) {
    if (_labels?.l10n.localeName == l10n.localeName) return;
    _labels = _RoomLabels(l10n);
    session.refresh();
  }

  String displayName(mx.Room room) => room.getLocalizedDisplayname(
    _labels ?? const mx.MatrixDefaultLocalizations(),
  );

  Future<Map<String, String>> invitees() async => {
    for (final contact in await session.contacts.watchContacts().first)
      contact.userId: contact.displayName,
  };

  Future<void> requestJoin(
    String address,
    String reason, {
    List<String>? via,
  }) async {
    await client.knockRoom(
      address,
      via: via,
      reason: reason.isEmpty ? null : reason,
    );
  }

  Future<ChatRef> createGroup(String name, List<String> invite) async {
    final id = await client.createGroupChat(
      groupName: name.isEmpty ? null : name,
      enableEncryption: true,
      invite: invite,
    );
    return refFor(id);
  }

  ChatRef refFor(String id) =>
      ChatRef(accountId: session.account.id, conversationId: id);
  mx.Room room(String id) => session.room(id)!;
  Stream<T> watchRooms<T>(T Function() read) => Stream.multi((out) {
    final sub = session.roomChanges.listen(
      (_) => out.add(read()),
      onDone: out.close,
    );
    out.onCancel = sub.cancel;
    out.add(read());
  });
  Iterable<mx.Room> get joined => client.rooms.where(
    (r) => r.membership == mx.Membership.join && !r.isSpace,
  );
}
