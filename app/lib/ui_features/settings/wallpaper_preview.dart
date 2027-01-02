// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';

/// Keep the sample conversation independent of wallpaper effects and edits.
class WallpaperPreviewMessages extends StatefulWidget {
  const WallpaperPreviewMessages({super.key});

  @override
  State<WallpaperPreviewMessages> createState() =>
      _WallpaperPreviewMessagesState();
}

class _WallpaperPreviewMessagesState extends State<WallpaperPreviewMessages> {
  final _time = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final desktop = AppLayout.isDesktop;
    return ExcludeFocus(
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MessageBubble(
              text: desktop
                  ? l.wallpaperSampleIncoming
                  : l.wallpaperPreviewQuestion,
              time: _time.subtract(const Duration(minutes: 1)),
              side: BubbleSide.incoming,
            ),
            MessageBubble(
              text: desktop
                  ? l.wallpaperSampleOutgoing
                  : l.wallpaperPositionHint,
              time: _time,
              side: BubbleSide.outgoing,
              sendStatus: MessageSendStatus.sendReceived,
            ),
          ],
        ),
      ),
    );
  }
}

/// In a split view only the tools scroll. In a small window the canvas and
/// tools share a single scroll view, leaving the dialog actions outside it.
class DesktopWallpaperPreview extends StatelessWidget {
  const DesktopWallpaperPreview({
    super.key,
    required this.background,
    required this.controls,
    required this.busy,
    required this.controller,
  });

  final Widget background, controls;
  final bool busy;
  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    final canvas = ClipRRect(
      borderRadius: BorderRadius.circular(AppDimens.menuRadius),
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Positioned.fill(child: background),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 16),
            child: RepaintBoundary(child: WallpaperPreviewMessages()),
          ),
        ],
      ),
    );
    final body = LayoutBuilder(
      builder: (context, bounds) {
        const toolsWidth = 304.0;
        const gap = 16.0;
        if (bounds.maxWidth >= 360 + gap + toolsWidth &&
            bounds.maxHeight >= 260) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: canvas),
              const SizedBox(width: gap),
              SizedBox(
                width: toolsWidth,
                child: SingleChildScrollView(child: controls),
              ),
            ],
          );
        }
        return SingleChildScrollView(
          controller: controller,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (bounds.maxHeight * .65).clamp(240.0, 320.0),
                ),
                child: canvas,
              ),
              const SizedBox(height: gap),
              controls,
            ],
          ),
        );
      },
    );
    // Keep feedback visible even with the canvas scrolled off screen.
    return Stack(
      fit: StackFit.expand,
      children: [
        body,
        if (busy)
          const Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(),
          ),
      ],
    );
  }
}
