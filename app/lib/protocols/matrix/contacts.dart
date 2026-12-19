// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

class MatrixContacts implements ContactService {
  MatrixContacts(this.session);
  final MatrixSession session;
  MatrixRooms get rooms => session.rooms;
  mx.Client get client => session.client;

  @override
  Stream<List<AccountBookmark>> watchBookmarks() => rooms.watchRooms(
    () => [
      for (final room in rooms.joined)
        if (!room.isDirectChat)
          AccountBookmark(
            account: session.account,
            roomId: room.id,
            displayName: rooms.displayName(room),
            open: () => session.conversations.restore(room.id),
          ),
    ],
  );

  @override
  Stream<List<AccountContact>> watchContacts() => rooms.watchRooms(
    () => [
      for (final r in rooms.joined)
        if (r.directChatMatrixID case final user?)
          AccountContact(
            account: session.account,
            userId: user,
            name: rooms.displayName(r),
            ref: rooms.refFor(r.id),
          ),
    ],
  );
  @override
  Stream<List<ContactRequest>> watchRequests() => Stream.value(const []);
  @override
  Stream<List<GroupInvitation>> watchInvitations() => rooms.watchRooms(
    () => [
      for (final r in client.rooms)
        if (r.membership == mx.Membership.invite)
          GroupInvitation(
            session.account,
            r.id,
            r
                    .getState(mx.EventTypes.RoomMember, session.account.userId)
                    ?.senderId ??
                r.id,
            r.latestEventReceivedTime,
          ),
    ],
  );
  @override
  Future<String?> openContact(AccountContact row) async {
    await session.conversations.restore(row.ref.conversationId);
    return row.ref.key;
  }

  @override
  Future<OpenChatResult> startChat(String raw) async {
    final address = raw.trim();
    final user = mx.UserId.tryParse(address);
    if (user == null && !address.startsWith('!') && !address.startsWith('#')) {
      return const OpenChatResult(invalidAddress: true);
    }
    final id = user == null
        ? await client.joinRoom(address)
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
      await rooms.room(invite.roomId).join(waitForSync: true);
      return AcceptInviteResult.joined(rooms.refFor(invite.roomId).key);
    } catch (_) {
      return const AcceptInviteResult.failed();
    }
  }
}
