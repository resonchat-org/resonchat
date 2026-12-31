// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/room/invite_member_sheet.dart';

typedef MemberIdentity = ({
  String address,
  String name,
  Widget Function() avatar,
});
typedef MemberSelection = void Function(BuildContext anchor, String id);
typedef MemberAction = ({
  String? directChatId,
  RoomRecipient? privateRecipient,
});
typedef ReadSummary = ({double fraction, VoidCallback? showDetails});

/// What the transcript can display or request from a room. Membership,
/// permissions and identity visibility are interpreted by the room adapter.
abstract interface class RoomPresentation {
  String get id;
  String? get subject;
  Iterable<String> get memberNames;
  RoomInvite? get invite;
  Widget? memberList(MemberSelection onSelected);

  /// Keep the address for actions even if multiple members have the same name.
  MemberIdentity? memberIdentity(String sender);
  String subtitle(AppLocalizations l10n);
  ReadSummary readSummary(BuildContext context, Set<String> readers);
  Future<MemberAction?> memberActions(
    BuildContext context,
    WidgetRef ref,
    String name,
  );
}
