// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/persistence/account/account_database.dart';

class RoomsDao extends DatabaseAccessor<AccountDatabase> {
  RoomsDao(super.db);

  $RoomEventsTable get _events => attachedDatabase.roomEvents;

  Stream<List<RoomActivity>> watchRoomActivity(String room) =>
      (select(_events)
            ..where((e) => e.room.equals(room))
            ..orderBy([
              (e) => OrderingTerm.asc(e.stamp),
              (e) => OrderingTerm.asc(e.sequence),
            ]))
          .map(
            (e) => RoomActivity(
              e.kind,
              DateTime.fromMillisecondsSinceEpoch(e.stamp),
              name: e.name,
              value: e.value,
            ),
          )
          .watch();

  static const _destroyedPrefix = 'destroyedRoom:';

  Future<Set<String>> destroyedRooms() async => {
    for (final row in await attachedDatabase.metadataDao.metaEntriesWithPrefix(
      _destroyedPrefix,
    ))
      row.key.substring(_destroyedPrefix.length),
  };

  Future<bool> roomDestroyed(String jid) async =>
      await attachedDatabase.metadataDao.metaValue('$_destroyedPrefix$jid') !=
      null;

  Future<void> markRoomDestroyed(String jid) async {
    await attachedDatabase.conversationsDao.clearRoomNick(jid);
    await attachedDatabase.metadataDao.setMetaValue(
      '$_destroyedPrefix$jid',
      '1',
    );
  }

  Future<void> clearRoomDestroyed(String jid) =>
      attachedDatabase.metadataDao.deleteMetaValue('$_destroyedPrefix$jid');

  Future<void> recordRoomActivity(
    String room,
    List<RoomActivity> events,
  ) => transaction(() async {
    if (events.any((event) => event.kind == RoomActivityKind.destroyed)) {
      await markRoomDestroyed(room);
    }
    await batch(
      (b) => b.insertAll(_events, [
        for (final event in events)
          RoomEventsCompanion.insert(
            room: room,
            stamp: event.at.millisecondsSinceEpoch,
            kind: event.kind,
            name: event.name,
            value: event.value,
          ),
      ]),
    );
    await customStatement(
      'DELETE FROM room_events WHERE sequence IN (SELECT sequence FROM room_events '
      'WHERE room=? ORDER BY stamp DESC, sequence DESC LIMIT -1 OFFSET 100)',
      [room],
    );
  });

  /// Saved MUC display roster, keyed by lowercased bare room JID.
  static const roomMembersPrefix = 'room_members:';

  static String roomMembersKey(String roomJid) =>
      '$roomMembersPrefix${roomJid.trim().toLowerCase()}';

  Future<String?> roomDescription(String jid) =>
      attachedDatabase.metadataDao.metaValue('room_description:$jid');

  Future<void> saveRoomDescription(String jid, String description) async {
    if (description.isEmpty) {
      return attachedDatabase.metadataDao.deleteMetaValue(
        'room_description:$jid',
      );
    }
    await attachedDatabase.metadataDao.setMetaValue(
      'room_description:$jid',
      description,
    );
    attachedDatabase.onCacheWrite?.call();
  }

  Future<void> saveRoomMembers(String roomJid, String json) async {
    await attachedDatabase.metadataDao.setMetaValue(
      roomMembersKey(roomJid),
      json,
    );
    attachedDatabase.onCacheWrite?.call();
  }

  /// Lowercased bare room JID → encoded occupant list.
  Future<Map<String, String>> roomMemberBlobs() async {
    final rows = await attachedDatabase.metadataDao.metaEntriesWithPrefix(
      roomMembersPrefix,
    );
    return {
      for (final row in rows)
        row.key.substring(roomMembersPrefix.length): row.value,
    };
  }

  Stream<List<RoomInvitation>> watchRoomInvitations() => (select(
    attachedDatabase.roomInvitations,
  )..orderBy([(r) => OrderingTerm.desc(r.invitedAt)])).watch();

  /// Upserts a pending room invitation (re-invites refresh the row).
  Future<void> upsertRoomInvitation({
    required String roomJid,
    required String fromJid,
    String password = '',
    String reason = '',
  }) async {
    await into(attachedDatabase.roomInvitations).insertOnConflictUpdate(
      RoomInvitationsCompanion.insert(
        roomJid: roomJid,
        fromJid: Value(fromJid),
        password: Value(password),
        reason: Value(reason),
        invitedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> removeRoomInvitation(String roomJid) async {
    await (delete(
      attachedDatabase.roomInvitations,
    )..where((r) => r.roomJid.equals(roomJid))).go();
  }

  Future<void> clearRoomState(String id) async {
    await clearRoomDestroyed(id);
    await attachedDatabase.metadataDao.deleteMetaValue(roomMembersKey(id));
    await saveRoomDescription(id, '');
  }

  Future<void> clearActivity(String room) async {
    await (delete(_events)..where((e) => e.room.equals(room))).go();
  }

  Future<void> expireActivity(DateTime cutoff) async {
    await (delete(_events)..where(
          (e) => e.stamp.isSmallerThanValue(cutoff.millisecondsSinceEpoch),
        ))
        .go();
  }
}
