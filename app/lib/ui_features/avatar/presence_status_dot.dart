// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/contacts/last_seen.dart'
    show presenceLabel;

/// White-ringed status dot at the bottom right of an avatar.
///
/// Colours follow Gajim status CSS (`gajim-status-online/away/dnd/offline`).
class PresenceStatusDot extends StatelessWidget {
  const PresenceStatusDot({
    super.key,
    required this.avatarRadius,
    this.show,
    this.statusLabel,
  });

  final double avatarRadius;
  final String? statusLabel;

  /// null = offline (grey).
  final PresenceShow? show;

  /// Gajim `default.css` status colours (`gajim-status-offline` = rgb(154,154,154)).
  static Color colorFor(PresenceShow? show) => switch (show) {
    null => const Color(0xFF9A9A9A),
    PresenceShow.online || PresenceShow.chat => const Color(0xFF66BF10),
    PresenceShow.away => const Color(0xFFFF8533),
    PresenceShow.dnd || PresenceShow.xa => const Color(0xFFE62E00),
  };

  @override
  Widget build(BuildContext context) {
    final diameter = avatarRadius * 2;
    final radius = diameter * (7 / 54);
    final ringWidth = diameter * (2 / 54);
    final insetRight = diameter * (6 / 54);
    final insetBottom = diameter * (8 / 54);
    final l10n = statusLabel == null
        ? Localizations.of<AppLocalizations>(context, AppLocalizations)
        : null;
    return Positioned(
      right: insetRight - radius,
      bottom: insetBottom - radius,
      child: Semantics(
        label: statusLabel ?? (l10n == null ? null : presenceLabel(l10n, show)),
        child: SizedBox.square(
          dimension: radius * 2,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
            ),
            child: Padding(
              padding: EdgeInsets.all(ringWidth),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colorFor(show),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget avatarWithPresence(
  Widget avatar,
  double radius,
  PresenceShow? show, {
  String? statusLabel,
}) => SizedBox.square(
  dimension: radius * 2,
  child: Stack(
    clipBehavior: Clip.none,
    children: [
      avatar,
      PresenceStatusDot(
        avatarRadius: radius,
        show: show,
        statusLabel: statusLabel,
      ),
    ],
  ),
);
