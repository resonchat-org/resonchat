// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Multi-account list chrome (via label / avatar halo) for [DialogCell].

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';

/// How far the account halo extends past the chat-list avatar.
///
/// The row is [AppDimens.chatsRowHeight] and the avatar is
/// [AppDimens.avatarChats], so this is the slack on each side. The halo
/// fades to nothing at that edge.
const accountHaloBleed = (AppDimens.chatsRowHeight - AppDimens.avatarChats) / 2;

/// Avatar wrapped in an account-colored halo.
///
/// The inside edge is a solid colour. Only the outside fades, and it
/// fades faster than a straight blend so the outer part is faint.
Widget accountAvatarRing({
  required Widget child,
  required Color accent,
  required bool show,
}) {
  if (!show) return child;
  // Paint into the row padding without shifting the title or avatar.
  return Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned.fill(
        left: -accountHaloBleed,
        top: -accountHaloBleed,
        right: -accountHaloBleed,
        bottom: -accountHaloBleed,
        child: CustomPaint(painter: _AccountHaloPainter(color: accent)),
      ),
      child,
    ],
  );
}

class _AccountHaloPainter extends CustomPainter {
  const _AccountHaloPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = size.shortestSide / 2;
    if (outer <= accountHaloBleed) return;
    final band = accountHaloBleed / outer;
    final gradient = RadialGradient(
      colors: [
        color,
        color,
        color.withValues(alpha: color.a * .32),
        color.withValues(alpha: 0),
      ],
      stops: [0, 1 - band * .85, 1 - band * .45, 1],
    );
    final bounds = Rect.fromCircle(center: center, radius: outer);
    canvas.drawCircle(
      center,
      outer,
      Paint()..shader = gradient.createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(covariant _AccountHaloPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Short “via this account” label under the title.
Widget accountViaText(
  BuildContext context,
  String accountBareJid,
  Color accent,
) {
  return Text(
    accountViaLabel(accountBareJid),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: accent, fontWeight: FontWeight.w600),
  );
}
