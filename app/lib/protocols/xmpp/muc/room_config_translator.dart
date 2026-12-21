// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Copinc `RoomConfigTranslator`: Prosody (and similar) return English form
// labels; map them to app l10n. Servers that honor `xml:lang` (ejabberd) may
// already send localized text — unknown strings pass through unchanged.
//
// Switch arms match Prosody's English strings literally (they say "room").

import 'package:resonchat/l10n/generated/app_localizations.dart';

/// Translates room-config form title / labels / option labels when the server
/// did not localize them.
String translateRoomConfigLabel(AppLocalizations l10n, String? label) {
  if (label == null || label.isEmpty) return '';

  if (label.startsWith('Configuration for ')) {
    return l10n.roomSettingsTitleForRoom(
      label.substring('Configuration for '.length),
    );
  }

  switch (label) {
    case 'Complete and submit this form to configure the room.':
      return l10n.roomSettingsInstructions;
    case 'Room information':
      return l10n.roomSettingsInfo;
    case 'Access to the room':
      return l10n.roomSettingsAccess;
    case 'Permissions in the room':
      return l10n.roomSettingsPermissions;
    case 'Other options':
      return l10n.roomSettingsOtherOptions;
    case 'Allow members to invite new members':
      return l10n.roomSettingsAllowMemberInvites;
    case 'Allow anyone to set the room\'s subject':
      return l10n.roomSettingsAllowSubjectChanges;
    case 'Choose whether anyone, or only moderators, may set the room\'s subject':
      return l10n.roomSettingsAllowSubjectChangesSummary;
    case 'Language tag for room (e.g. \'en\', \'de\', \'fr\' etc.)':
      return l10n.roomSettingsLanguage;
    case 'Indicate the primary language spoken in this room':
      return l10n.roomSettingsLanguageSummary;
    case 'Only allow members to join':
      return l10n.roomSettingsMembersOnly;
    case 'Enable this to only allow access for room owners, admins and members':
      return l10n.roomSettingsMembersOnlySummary;
    case 'Moderated (require permission to speak)':
      return l10n.roomSettingsModerated;
    case 'In moderated rooms occupants must be given permission to speak by a room moderator':
      return l10n.roomSettingsModeratedSummary;
    case 'Persistent (room should remain even when it is empty)':
      return l10n.roomSettingsPersistent;
    case 'Rooms are automatically deleted when they are empty, unless this option is enabled':
      return l10n.roomSettingsPersistentSummary;
    case 'Only show participants with roles:':
      return l10n.roomSettingsPresenceBroadcast;
    case 'Include room information in public lists':
      return l10n.roomSettingsPublic;
    case 'Enable this to allow people to find the room':
      return l10n.roomSettingsPublicSummary;
    case 'Description':
      return l10n.roomDescription;
    case 'A brief description of the room':
      return l10n.roomDescriptionHint;
    case 'Title':
      return l10n.roomName;
    case 'Password':
      return l10n.password;
    case 'Addresses (JIDs) of room occupants may be viewed by:':
      return l10n.roomSettingsAddressVisibility;
    case 'Maximum number of history messages returned by room':
      return l10n.roomSettingsHistoryLength;
    case 'Specify the maximum number of previous messages that should be sent to users when they join the room':
      return l10n.roomSettingsHistoryLengthSummary;
    case 'Default number of history messages returned by room':
      return l10n.roomSettingsDefaultHistory;
    case 'Specify the number of previous messages sent to new users when they join the room':
      return l10n.roomSettingsDefaultHistorySummary;
    case 'Archive chat on server':
      return l10n.roomSettingsEnableArchiving;
    case 'URL where this room can be joined':
      return l10n.roomSettingsWebchatUrl;
    case 'Moderators only':
      return l10n.roomSettingsModeratorsOnly;
    case 'Anyone':
      return l10n.everyone;
    case 'moderator':
      return l10n.roomModerator;
    case 'participant':
      return l10n.roomParticipant;
    case 'visitor':
      return l10n.roomVisitor;
    case 'none':
      return l10n.roomSettingsNone;
    case 'Always allow private messages to moderators':
      return l10n.roomSettingsAllowModeratorMessages;
    case 'Allow private messages from':
      return l10n.roomSettingsPrivateMessageSenders;
    case 'Everyone':
      return l10n.everyone;
    case 'Participants':
      return l10n.roomParticipants;
    case 'Moderators':
      return l10n.roomModerators;
    case 'Members':
      return l10n.members;
    case 'No one':
      return l10n.roomSettingsNoOne;
    default:
      return label;
  }
}
