// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui/chat/room_presentation.dart';

class MatrixRoomPresentation implements RoomPresentation {
  MatrixRoomPresentation(this.room);
  final mx.Room room;
  @override
  String get id => room.id;
  @override
  String? get subject => null;
  @override
  Iterable<String> get memberNames =>
      room.getParticipants().map((member) => member.id);
  @override
  String subtitle(AppLocalizations l10n) =>
      room.topic.isEmpty ? room.id : room.topic;
  @override
  Widget? avatar(String name, String sender) => null;
  @override
  ReadSummary readSummary(BuildContext context, Set<String> readers) =>
      (fraction: 0, showDetails: null);
  @override
  Future<MemberAction?> memberActions(
    BuildContext context,
    WidgetRef ref,
    String name,
  ) async {
    final other = mx.UserId.tryParse(name);
    if (other == null || other == room.client.userID) return null;
    return (
      directChatId: await room.client.startDirectChat(
        other,
        enableEncryption: true,
      ),
      privateRecipient: null,
    );
  }
}
