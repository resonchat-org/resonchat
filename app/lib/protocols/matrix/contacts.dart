// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

typedef MatrixJoinRequest = ({MatrixSession session, mx.User member});

/// Resolves Matrix user IDs, room IDs and aliases for the selected account.
class MatrixContacts implements ContactService {
  MatrixContacts(this.session);
  final MatrixSession session;
  MatrixRooms get rooms => session.rooms;
  mx.Client get client => session.client;

  @override
  Stream<List<AccountBookmark>> watchBookmarks() => rooms.watchRooms(
    () => [
      for (final room in rooms.joined)
        if (matrixDisplayPeer(room) == null)
          AccountBookmark(
            account: session.account,
            roomId: room.id,
            displayName: rooms.displayName(room),
            open: () => session.conversations.restore(room.id),
          ),
    ],
  );

  @override
  Stream<List<AccountContact>> watchContacts() => rooms.watchRooms(() {
    // Multiple DMs can exist for one Matrix user. Open the most recent one.
    final chats = <String, mx.Room>{};
    for (final room in rooms.joined) {
      final user = matrixDisplayPeer(room);
      if (user == null) continue;
      final old = chats[user];
      if (old == null ||
          room.latestEventReceivedTime.isAfter(old.latestEventReceivedTime)) {
        chats[user] = room;
      }
    }
    return [
      for (final entry in chats.entries)
        AccountContact(
          account: session.account,
          userId: entry.key,
          name: rooms.displayName(entry.value),
          ref: rooms.refFor(entry.value.id),
        ),
    ];
  });

  Stream<List<MatrixJoinRequest>> watchJoinRequests() {
    final cache = <mx.Room, List<mx.User>>{};
    final dirty = <String>{};
    final stream = rooms.watchRooms(() {
      final joined = client.rooms
          .where(
            (r) =>
                r.membership == mx.Membership.join &&
                (r.canInvite || r.canKick),
          )
          .toSet();
      cache.removeWhere(
        (room, _) => !joined.contains(room) || dirty.contains(room.id),
      );
      dirty.clear();
      return [
        for (final room in joined)
          for (final member in cache.putIfAbsent(
            room,
            () => room.getParticipants([mx.Membership.knock]),
          ))
            if (!session.blocks.contains(member.id) &&
                (room.canInvite || member.canKick))
              (session: session, member: member),
      ];
    });
    return Stream.multi((out) {
      final changes = client.onRoomState.stream.listen((e) {
        if (e.state.type == mx.EventTypes.RoomMember) dirty.add(e.roomId);
      });
      final sub = stream.listen(
        out.add,
        onDone: out.close,
        onError: out.addError,
      );
      out.onCancel = () async {
        await changes.cancel();
        await sub.cancel();
      };
    });
  }

  @override
  Stream<List<ContactRequest>> watchRequests() => Stream.value(const []);
  @override
  Stream<List<GroupInvitation>> watchInvitations() => rooms
      .watchRooms(
        () => [
          for (final r in client.rooms)
            if (r.membership == mx.Membership.invite &&
                !session.blocks.contains(
                  r
                      .getState(
                        mx.EventTypes.RoomMember,
                        session.account.userId,
                      )
                      ?.senderId,
                ))
              GroupInvitation(
                session.account,
                r.id,
                r
                        .getState(
                          mx.EventTypes.RoomMember,
                          session.account.userId,
                        )
                        ?.senderId ??
                    r.id,
                r.latestEventReceivedTime,
                displayName: r.name.isEmpty ? r.directChatMatrixID : r.name,
                kind: r.isSpace
                    ? InvitationKind.space
                    : r.isDirectChat
                    ? InvitationKind.direct
                    : InvitationKind.group,
              ),
        ],
      )
      .asyncMap((rows) async {
        final messages = await globalDatabase.preferencesDao.strangerMessages();
        final invites = await globalDatabase.preferencesDao.strangerInvites();
        final known = {
          for (final r in client.rooms)
            if (r.membership == mx.Membership.join && r.isDirectChat)
              r.directChatMatrixID,
        };
        return rows
            .where(
              (r) =>
                  known.contains(r.sender) ||
                  (r.kind == InvitationKind.direct
                      ? messages != StrangerMessages.ignore
                      : invites),
            )
            .toList();
      });
  @override
  Future<String?> openContact(AccountContact row) async {
    await session.conversations.restore(row.ref.conversationId);
    return row.ref.key;
  }

  @override
  Future<OpenChatResult> startChat(String raw) => openAddress(raw);

  Future<OpenChatResult> openAddress(String raw, {List<String>? via}) async {
    final address = raw.trim();
    final user = mx.UserId.tryParse(address);
    if (user == null && !isMatrixRoomAddress(address)) {
      return const OpenChatResult(invalidAddress: true);
    }
    final joined = address.startsWith('!') ? session.room(address) : null;
    final id = user == null
        ? joined?.membership == mx.Membership.join
              ? joined!.id
              : await client.joinRoom(address, via: via)
        : await client.startDirectChat(user, enableEncryption: true);
    if (client.getRoomById(id)?.membership != mx.Membership.join) {
      await client
          .waitForRoomInSync(id, join: true)
          .timeout(const Duration(seconds: 30));
    }
    await session.conversations.restore(id);
    return OpenChatResult(chatKey: rooms.refFor(id).key);
  }

  @override
  Future<void> declineInvite(GroupInvitation invite) =>
      rooms.room(invite.roomId).leave();
  @override
  Future<AcceptInviteResult> acceptInvite(
    GroupInvitation invite, {
    required String nick,
  }) async {
    try {
      await rooms
          .room(invite.roomId)
          .join(waitForSync: true)
          .timeout(const Duration(seconds: 30));
      return AcceptInviteResult.joined(rooms.refFor(invite.roomId).key);
    } catch (error) {
      return AcceptInviteResult.failed(error);
    }
  }
}
