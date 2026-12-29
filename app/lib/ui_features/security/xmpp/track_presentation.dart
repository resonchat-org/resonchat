// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/ui_features/chat/message/message_security.dart';

extension TrackPresentation on Track {
  IconData get icon => switch (this) {
    Track.none => Icons.close,
    Track.omemo => Icons.shield_outlined,
    Track.pqOmemo => Icons.shield,
  };
  String localizedDescription(AppLocalizations l10n) =>
      scheme.localizedDescription(l10n);
  String localizedShortLabel(AppLocalizations l10n) =>
      scheme.localizedShortLabel(l10n);
}
