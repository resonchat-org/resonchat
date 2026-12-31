// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/room_address.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';

typedef DirectoryPage = ({
  String query,
  List<mx.PublishedRoomsChunk> rooms,
  String? next,
});

typedef MatrixRoomAudience = ({mx.UserId? peer, bool showMembers});

/// m.direct identifies the intended peer even when we created the room.
/// Missing lazy-sync counts are unknown. Explicit membership changes win.
MatrixRoomAudience matrixRoomAudience(mx.Room room) {
  const group = (peer: null, showMembers: true);
  const empty = (peer: null, showMembers: false);
  final peer = room.directChatMatrixID;
  if (peer == null || room.isSpace) return group;
  final self = room.client.userID;
  final joined = room.summary.mJoinedMemberCount;
  if ((joined ?? 0) > 2 || (room.summary.mInvitedMemberCount ?? 0) > 0) {
    return group;
  }
  for (final user in room.getParticipants(const [
    mx.Membership.join,
    mx.Membership.invite,
  ])) {
    if (user.id != self && user.id != peer) return group;
  }
  final membership = room
      .getState(mx.EventTypes.RoomMember, peer)
      ?.content['membership'];
  if (membership == 'invite') return group;
  if (peer == self ||
      room.membership != mx.Membership.join ||
      (joined != null && joined != 2) ||
      (membership != null && membership != 'join')) {
    return empty;
  }
  return (peer: peer, showMembers: false);
}

mx.UserId? matrixDisplayPeer(mx.Room room) => matrixRoomAudience(room).peer;

/// Calls, automatic replies and scheduled sends require positive confirmation.
bool isMatrixDirectPeer(mx.Room room, String peer) =>
    room.summary.mJoinedMemberCount == 2 &&
    room.summary.mInvitedMemberCount == 0 &&
    matrixDisplayPeer(room) == peer;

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

  String? topic(String id) => session.room(id)?.topic;

  Future<DirectoryPage> directoryPage(
    String query, [
    DirectoryPage? previous,
  ]) async {
    final page = await client.queryPublicRooms(
      filter: query.isEmpty
          ? null
          : mx.PublicRoomQueryFilter(genericSearchTerm: query),
      since: previous?.next,
      limit: 30,
    );
    final byId = {
      for (final room in previous?.rooms ?? const <mx.PublishedRoomsChunk>[])
        room.roomId: room,
      for (final room in page.chunk) room.roomId: room,
    };
    return (
      query: query,
      rooms: byId.values.toList(),
      next: page.nextBatch == previous?.next ? null : page.nextBatch,
    );
  }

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

  String get aliasServer => mx.UserId(session.account.userId).domain!;

  Future<void> setMainAlias(mx.Room room, mx.RoomAlias alias) async {
    const type = mx.EventTypes.RoomCanonicalAlias;
    // The SDK setter replaces the whole event, dropping alternate aliases.
    final content = await client
        .getRoomStateWithKey(room.id, type, '')
        .catchError((Object error) {
          if (error is mx.MatrixException && error.errcode == 'M_NOT_FOUND') {
            return <String, dynamic>{};
          }
          throw error;
        });
    if (!(await client.getLocalAliases(room.id)).contains(alias)) {
      await client.setRoomAlias(alias, room.id);
    }
    await client.setRoomStateWithKey(room.id, type, '', {
      ...content,
      'alias': alias,
      if (content['alt_aliases'] case final List aliases)
        'alt_aliases': aliases.where((item) => item != alias).toList(),
    });
  }

  String? suggestAddress() =>
      localRoomAlias(pronounceableRoomLocalpart(), aliasServer);

  Future<ChatRef> createChannel(String name, String address) async {
    final alias = localRoomAlias(address, aliasServer);
    if (alias == null) throw const FormatException();
    final title = name.trim();
    // createGroupChat does not accept a room alias. Keep creation atomic.
    final id = await client.createRoom(
      name: title.isEmpty ? null : title,
      roomAliasName: alias.localpart,
      visibility: mx.Visibility.public,
      preset: mx.CreateRoomPreset.publicChat,
    );
    if (client.getRoomById(id) == null) {
      await client.waitForRoomInSync(id, join: true);
    }
    return refFor(id);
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
