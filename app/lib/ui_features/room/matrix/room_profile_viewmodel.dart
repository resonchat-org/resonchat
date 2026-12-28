// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

class MatrixRoomProfileViewModel {
  MatrixRoomProfileViewModel(this.session, this.id);
  final MatrixSession session;
  final String id;
  mx.Room? get room => session.room(id);
  mx.Room get _room => session.rooms.room(id);

  Future<KeyVerification> verify(mx.UserId user) async {
    final client = session.client;
    await client.updateUserDeviceKeys(additionalUsers: {user});
    final keys = client.userDeviceKeys[user];
    if (keys == null) throw StateError('Missing device keys');
    final request = await keys.startVerification(
      newDirectChatEnableEncryption: true,
    );
    session.trackVerification(request);
    return request;
  }

  bool get canChangeAvatar =>
      matrixRoomAudience(_room).showMembers &&
      _room.canChangeStateEvent(mx.EventTypes.RoomAvatar);
  bool get canEnableEncryption =>
      !_room.encrypted && _room.canChangeStateEvent(mx.EventTypes.Encryption);
  bool get canRename => _room.canChangeStateEvent(mx.EventTypes.RoomName);
  bool get canEditTopic => _room.canChangeStateEvent(mx.EventTypes.RoomTopic);
  Future<void> publishAvatar(mx.MatrixFile file) async {
    await _room.setAvatar(file);
  }

  Future<void> enableEncryption() => _room.enableEncryption();
  Future<void> rename(String name) async {
    await _room.setName(name);
  }

  Future<void> setTopic(String topic) async {
    await _room.setDescription(topic);
  }

  Future<void> setJoinRule(mx.JoinRules rule) => _room.setJoinRules(rule);
  Future<void> leave() => _room.leave();
}
