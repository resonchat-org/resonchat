// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';

extension TrackAdviceMessage on TrackAdvice {
  String localizedMessage(AppLocalizations l10n) => switch (blocked) {
    null => l10n.pqNowPossible,
    final reason =>
      '${reason.localizedConsequence(l10n)} ${l10n.messagesOnTrackWillAsk(track.label)}',
  };
}

extension TrackBlockedMessage on TrackBlocked {
  String localizedTitle(AppLocalizations l10n) => switch (this) {
    TrackBlocked.unknownPeers => l10n.trackBlockedUnknownPeersTitle,
    TrackBlocked.unreachableDevices => l10n.trackBlockedUnreachableTitle,
    TrackBlocked.omemoUnavailable => l10n.trackBlockedStandardTitle,
    TrackBlocked.pqOmemoUnavailable => l10n.trackBlockedPqTitle,
  };

  String localizedConsequence(AppLocalizations l10n) => switch (this) {
    TrackBlocked.unknownPeers => l10n.trackBlockedUnknownPeersConsequence,
    TrackBlocked.unreachableDevices => l10n.trackBlockedUnreachableConsequence,
    TrackBlocked.omemoUnavailable => l10n.trackBlockedStandardConsequence,
    TrackBlocked.pqOmemoUnavailable => l10n.trackBlockedPqConsequence,
  };

  String localizedOutcome(AppLocalizations l10n) => switch (this) {
    TrackBlocked.unknownPeers => l10n.trackBlockedUnknownPeersOutcome,
    TrackBlocked.unreachableDevices => l10n.trackBlockedUnreachableOutcome,
    TrackBlocked.omemoUnavailable => l10n.trackBlockedStandardOutcome,
    TrackBlocked.pqOmemoUnavailable => l10n.trackBlockedPqOutcome,
  };
}
