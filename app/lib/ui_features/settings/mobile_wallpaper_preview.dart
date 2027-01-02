// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';

/// The preview stays the size of the transcript, even with a tool open.
class MobileWallpaperPreview extends StatefulWidget {
  const MobileWallpaperPreview({
    super.key,
    required this.background,
    required this.menu,
    required this.onCrop,
    required this.onApply,
    required this.tools,
    required this.busy,
    required this.error,
  });

  final Widget background;
  final List<AppMenuEntry<VoidCallback>> menu;
  final VoidCallback? onCrop, onApply;
  final Widget tools;
  final bool busy;
  final String? error;

  @override
  State<MobileWallpaperPreview> createState() => _MobileWallpaperPreviewState();
}

class _MobileWallpaperPreviewState extends State<MobileWallpaperPreview> {
  final _time = DateTime.now();

  Future<void> _openMenu() async {
    final action = await showAppContextMenu<VoidCallback>(
      context,
      anchor: Rect.zero,
      overlayFromTop: true,
      entries: widget.menu,
    );
    if (mounted) action?.call();
  }

  Widget _messages(BuildContext context) {
    final l = context.l10n;
    return IgnorePointer(
      child: Column(
        children: [
          MessageBubble(
            text: l.wallpaperPreviewQuestion,
            time: _time.subtract(const Duration(minutes: 1)),
            side: BubbleSide.incoming,
          ),
          MessageBubble(
            text: l.wallpaperPositionHint,
            time: _time,
            side: BubbleSide.outgoing,
            sendStatus: MessageSendStatus.sendReceived,
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final photo = widget.onCrop != null;
    Widget glass(Widget child) => GlassPanel(
      radius: kMinInteractiveDimension / 2,
      fill: chatBarGlassFill(scheme),
      child: child,
    );
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          widget.background,
          SafeArea(
            minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    glass(const BackButton()),
                    const SizedBox(width: 8),
                    Expanded(
                      child: glass(
                        Container(
                          alignment: Alignment.center,
                          constraints: const BoxConstraints(
                            minHeight: kMinInteractiveDimension,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            photo ? l.wallpaperPreview : l.appearanceBackground,
                            style: theme.textTheme.titleMedium,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                    if (widget.menu.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      glass(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (photo)
                              IconButton(
                                tooltip: l.photoCrop,
                                icon: const Icon(Icons.crop),
                                onPressed: widget.onCrop,
                              ),
                            IconButton(
                              tooltip: l.moreOptions,
                              icon: const Icon(Icons.more_vert),
                              onPressed: _openMenu,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (_, bounds) => Align(
                      alignment: Alignment.bottomCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: SingleChildScrollView(
                          hitTestBehavior: HitTestBehavior.deferToChild,
                          primary: false,
                          reverse: true,
                          child: Column(
                            children: [
                              if (photo && bounds.maxHeight >= 250)
                                _messages(context),
                              if (widget.error case final error?)
                                Semantics(
                                  liveRegion: true,
                                  child: Material(
                                    color: scheme.errorContainer,
                                    borderRadius: BorderRadius.circular(
                                      AppDimens.menuRadius,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text(
                                        error,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: scheme.onErrorContainer,
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                              widget.tools,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (widget.busy) const LinearProgressIndicator(),
                FilledButton(
                  onPressed: widget.onApply,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      kMinInteractiveDimension,
                    ),
                  ),
                  child: Text(l.wallpaperApply),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Show one adjustment at a time, leaving the wallpaper visible above it.
class WallpaperTools extends StatefulWidget {
  const WallpaperTools({super.key, required this.blur, required this.filter});
  final Widget blur, filter;

  @override
  State<WallpaperTools> createState() => _WallpaperToolsState();
}

class _WallpaperToolsState extends State<WallpaperTools> {
  bool? _showBlur;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    Widget toggle(bool blur, IconData icon, String label) => Semantics(
      expanded: _showBlur == blur,
      child: TextButton.icon(
        onPressed: () =>
            setState(() => _showBlur = _showBlur == blur ? null : blur),
        icon: Icon(icon),
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: _showBlur == blur
              ? scheme.onPrimary
              : scheme.onSurface,
          backgroundColor: _showBlur == blur ? scheme.primary : null,
        ),
        label: Text(label),
      ),
    );
    return GlassPanel(
      radius: AppDimens.cardRadius,
      fill: chatBarGlassFill(scheme),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_showBlur case final blur?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: blur ? widget.blur : widget.filter,
            ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                toggle(true, Icons.blur_on, l.wallpaperBlur),
                toggle(false, Icons.filter_vintage_outlined, l.wallpaperFilter),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
