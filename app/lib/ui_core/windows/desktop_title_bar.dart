// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

// Compact Material 3 window title bar for Linux. The GTK header bar is
// removed in the Linux runner; this bar owns dragging and window controls.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/tiling_desktop.dart';
import 'package:resonchat/ui_core/widgets/resonchat_logo.dart';
import 'package:resonchat/ui_core/windows/window_frame.dart';

const _windowChannel = MethodChannel('org.resonchat.resonchat/window');
const _titleBarHeight = 38.0;

class DesktopTitleBar extends StatefulWidget {
  const DesktopTitleBar({super.key, required this.child, this.hideForTiling});

  final Widget child;

  /// Overrides [isTilingDesktop] when non-null (used by tests).
  final bool? hideForTiling;

  @override
  State<DesktopTitleBar> createState() => _DesktopTitleBarState();
}

class _DesktopTitleBarState extends State<DesktopTitleBar> {
  late bool _available;
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    // Tiling compositors (niri, sway, Hyprland, …) manage windows themselves;
    // drawing our own 38 dp bar there just duplicates their chrome.
    final hidden = widget.hideForTiling ?? isTilingDesktop;
    _available =
        !hidden && !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
    if (_available) _invoke('isMaximized');
  }

  Future<void> _invoke(String method, [int? edge]) async {
    if (!_available) return;
    try {
      final result = await _windowChannel.invokeMethod<Object?>(method, edge);
      if (!mounted) return;
      if (result is bool) {
        setState(() => _maximized = result);
      }
    } on MissingPluginException {
      if (mounted) setState(() => _available = false);
    } on PlatformException {
      // A window manager may refuse an individual action; keep the bar usable.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return widget.child;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final media = MediaQuery.of(context);
    final titleBar = SizedBox(
      height: _titleBarHeight,
      child: Material(
        color: scheme.surface,
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => _invoke('beginMoveDrag'),
                onDoubleTap: () => _invoke('toggleMaximize'),
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    ResonChatLogo(size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.appName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _CaptionButton(
              tooltip: l10n.windowMinimize,
              icon: Icons.remove,
              onPressed: () => _invoke('minimize'),
            ),
            _CaptionButton(
              tooltip: _maximized ? l10n.windowRestore : l10n.windowMaximize,
              icon: _maximized
                  ? Icons.filter_none_rounded
                  : Icons.crop_square_rounded,
              onPressed: () => _invoke('toggleMaximize'),
            ),
            _CaptionButton(
              tooltip: l10n.close,
              icon: Icons.close,
              close: true,
              onPressed: () => _invoke('close'),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
    return WindowFrame(
      onStart: _maximized
          ? null
          : (edge) => _invoke('beginResizeDrag', edge.index),
      child: Column(
        children: [
          titleBar,
          Expanded(
            child: MediaQuery(
              data: media.copyWith(
                size: Size(
                  media.size.width,
                  (media.size.height - _titleBarHeight).clamp(
                    0.0,
                    double.infinity,
                  ),
                ),
              ),
              child: widget.child,
            ),
          ),
        ],
      ),
    );
  }
}

class _CaptionButton extends StatelessWidget {
  const _CaptionButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.close = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool close;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: tooltip,
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon, size: 15),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          minimumSize: const Size(34, 28),
          fixedSize: const Size(34, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: scheme.onSurfaceVariant,
          hoverColor: close
              ? scheme.errorContainer
              : scheme.surfaceContainerHigh,
          highlightColor: close
              ? scheme.errorContainer
              : scheme.surfaceContainerHighest,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }
}
