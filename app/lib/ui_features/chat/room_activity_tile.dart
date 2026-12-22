// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/l10n/l10n.dart';

class RoomActivityTile extends StatelessWidget {
  const RoomActivityTile(this.event, {super.key});
  final RoomActivity event;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final label = switch (event.kind) {
      RoomActivityKind.joined => l.roomEventJoined(event.name),
      RoomActivityKind.left => l.roomEventLeft(event.name),
      RoomActivityKind.invited => l.roomEventInvited(event.name),
      RoomActivityKind.inviteRevoked => l.roomEventInviteRevoked(event.name),
      RoomActivityKind.inviteDeclined => l.roomEventInviteDeclined(event.name),
      RoomActivityKind.requested => l.roomEventRequested(event.name),
      RoomActivityKind.requestWithdrawn => l.roomEventRequestWithdrawn(
        event.name,
      ),
      RoomActivityKind.requestDenied => l.roomEventRequestDenied(event.name),
      RoomActivityKind.kicked => l.roomEventKicked(event.name),
      RoomActivityKind.banned => l.roomEventBanned(event.name),
      RoomActivityKind.unbanned => l.roomEventUnbanned(event.name),
      RoomActivityKind.renamed => l.roomEventRenamed(event.name, event.value),
      RoomActivityKind.owner => l.roomEventOwner(event.name),
      RoomActivityKind.admin => l.roomEventAdmin(event.name),
      RoomActivityKind.member => l.roomEventMember(event.name),
      RoomActivityKind.unaffiliated => l.roomEventUnaffiliated(event.name),
      RoomActivityKind.moderator => l.roomEventModerator(event.name),
      RoomActivityKind.participant => l.roomEventParticipant(event.name),
      RoomActivityKind.visitor => l.roomEventVisitor(event.name),
      RoomActivityKind.topic => l.roomEventTopic(event.value),
      RoomActivityKind.topicCleared => l.roomEventTopicCleared,
      RoomActivityKind.roomName => l.roomEventRoomName(event.value),
      RoomActivityKind.roomNameCleared => l.roomEventRoomNameCleared,
      RoomActivityKind.settings => l.roomEventSettings,
      RoomActivityKind.powerLevel => l.roomEventPowerLevel(
        event.name,
        event.value,
      ),
      RoomActivityKind.permissions => l.roomEventPermissions,
      RoomActivityKind.joinRules => l.roomEventJoinRules,
      RoomActivityKind.history => l.roomEventHistory,
      RoomActivityKind.guestAccess => l.roomEventGuestAccess,
      RoomActivityKind.address => l.roomEventAddress,
      RoomActivityKind.upgraded => l.roomEventUpgraded,
      RoomActivityKind.encrypted => l.roomEventEncrypted,
      RoomActivityKind.destroyed => l.destroyRoomSucceeded,
    };
    final time = TimeOfDay.fromDateTime(event.at).format(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Text(
              '$label · $time',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ),
      ),
    );
  }
}
