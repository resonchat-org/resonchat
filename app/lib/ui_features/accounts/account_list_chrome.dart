// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_features/accounts/account_color.dart';

// Use the same narrow halo in lists and chat headers.
const _bleed = 4.0;

/// Identity belongs to the avatar. Its outer ring identifies the local account.
class AccountRing extends ConsumerWidget {
  const AccountRing({
    super.key,
    required this.accountId,
    required this.child,
    this.show = true,
  });
  final String accountId;
  final Widget child;
  final bool show;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!show) return child;
    final marker = ref.watch(
      accountMarkersProvider.select(
        (markers) => markers.length > 1 ? markers[accountId] : null,
      ),
    );
    if (marker == null) return child;
    final hasName = marker.label != marker.userId;
    final theme = Theme.of(context);
    final foreground =
        theme.tooltipTheme.textStyle?.color ??
        theme.colorScheme.onInverseSurface;
    return Semantics(
      tooltip: hasName ? '${marker.label} ${marker.userId}' : marker.userId,
      child: Tooltip(
        excludeFromSemantics: true,
        // Mouse hover still works without stealing mobile long presses.
        triggerMode: TooltipTriggerMode.manual,
        richMessage: WidgetSpan(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AccountDot(accountId),
              const SizedBox(width: 8),
              if (hasName) ...[
                Flexible(
                  child: Text(
                    marker.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                flex: 2,
                child: Text(
                  marker.userId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: hasName
                        ? foreground.withValues(alpha: .8)
                        : foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
        child: accountAvatarRing(accent: marker.color, child: child),
      ),
    );
  }
}

/// Avatar wrapped in an account-colored halo.
///
/// The inside edge is a solid colour. Only the outside fades, and it
/// fades faster than a straight blend so the outer part is faint.
Widget accountAvatarRing({required Widget child, required Color accent}) {
  // Paint into the row padding without shifting the title or avatar.
  return Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned.fill(
        left: -_bleed,
        top: -_bleed,
        right: -_bleed,
        bottom: -_bleed,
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
    if (outer <= _bleed) return;
    final band = _bleed / outer;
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
