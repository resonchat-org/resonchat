// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/contacts/last_seen.dart'
    show presenceLabel;

/// Telegram ListCell online circle: white ring + coloured fill at bottom-right.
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
    // Keep the previous footprint; Material glyphs already include a small inset.
    final outer = diameter * (7 / 54);
    final insetRight = diameter * (6 / 54);
    final insetBottom = diameter * (8 / 54);
    final l10n = statusLabel == null
        ? Localizations.of<AppLocalizations>(context, AppLocalizations)
        : null;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final icon = switch (show) {
      null => Icons.circle_outlined,
      PresenceShow.online || PresenceShow.chat => Icons.circle,
      PresenceShow.away || PresenceShow.xa => Icons.schedule,
      PresenceShow.dnd => Icons.do_not_disturb_on,
    };
    // Darken pale status colors on light surfaces. Shape also works in monochrome.
    final ink = MediaQuery.highContrastOf(context)
        ? scheme.onSurface
        : Color.lerp(
            colorFor(show),
            scheme.onSurface,
            theme.brightness == Brightness.light ? .35 : .15,
          );

    // Centre of the dot sits insetRight/insetBottom from the avatar corner
    // (Telegram ListCell: avatar.right - 6dp, avatar.bottom - 8dp).
    return Positioned(
      right: insetRight - outer,
      bottom: insetBottom - outer,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: theme.scaffoldBackgroundColor,
        ),
        child: Icon(
          icon,
          color: ink,
          size: outer * 2,
          semanticLabel:
              statusLabel ?? (l10n == null ? null : presenceLabel(l10n, show)),
          applyTextScaling: false,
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
