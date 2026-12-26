// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Full-screen image viewer. Telegram-style: Hero from the bubble, pinch and
// double-tap zoom, drag down (or back) to dismiss, with a save action.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/save_destination.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chat/message_sticker_actions.dart';
import 'package:resonchat/ui_features/chat/sticker_album_dialogs.dart';

Future<void> openChatImage(
  BuildContext context,
  ChatMessage m,
  Uint8List bytes, {
  String heroTag = '',
  required String chatKey,
}) {
  Widget viewer(BuildContext context) => MediaViewerPage(
    bytes: bytes,
    title: m.mediaName,
    heroTag: heroTag,
    onAddSticker: () => saveChatImageToStickers(
      context,
      chatKey: chatKey,
      message: m,
      bytes: bytes,
    ),
    onSave: () => mediaStore.copyToPublic(
      m.localPath,
      mime: m.mediaMime,
      preferredName: m.mediaName.isNotEmpty ? m.mediaName : 'image',
    ),
  );
  final windows = DesktopWindows.maybeOf(context);
  if (windows != null) return windows.showTask(DesktopTask.viewer, viewer);
  final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      transitionDuration: reduceMotion
          ? Duration.zero
          : kPageTransitionDuration,
      reverseTransitionDuration: reduceMotion
          ? Duration.zero
          : kPageReverseTransitionDuration,
      pageBuilder: (context, animation, secondaryAnimation) => viewer(context),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (reduceMotion) return child;
        return FadeThroughTransition(
          animation: animation,
          secondaryAnimation: secondaryAnimation,
          fillColor: Colors.black,
          child: child,
        );
      },
    ),
  );
}

Future<void> saveMessageFile(BuildContext context, ChatMessage message) {
  final name = message.mediaName.isNotEmpty
      ? message.mediaName
      : context.l10n.file;
  return _saveWithFeedback(
    context,
    () => mediaStore.copyToPublic(
      message.localPath,
      mime: message.mediaMime,
      preferredName: name,
    ),
  );
}

Future<void> _saveWithFeedback(
  BuildContext context,
  Future<String> Function() save,
) async {
  final l10n = context.l10n;
  try {
    final path = await save();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(kIsWeb ? l10n.downloadStarted : l10n.savedToPath(path)),
      ),
    );
  } on SaveCancelled {
    return;
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.fileSaveFailed('$e'))));
  }
}

class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.bytes,
    this.title = '',
    this.heroTag = '',
    this.onSave,
    this.onAddSticker,
  });

  final Uint8List bytes;
  final String title;
  final String heroTag;

  /// Returns the saved path (shown in a snackbar); throws on failure.
  final Future<String> Function()? onSave;

  /// Adds this image to the custom sticker list and returns feedback text.
  final Future<String?> Function()? onAddSticker;

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<MediaViewerPage>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  late final AnimationController _settle;
  double _scale = 1;
  double _drag = 0;
  double _dragStart = 0;
  bool _saving = false;
  bool _addingSticker = false;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(vsync: this, duration: kMotionFast)
      ..addListener(_onSettleTick);
    _transform.addListener(_onTransform);
  }

  void _onTransform() {
    final s = _transform.value.getMaxScaleOnAxis();
    if ((s - _scale).abs() > 0.01) {
      setState(() => _scale = s);
    }
  }

  void _onSettleTick() {
    if (!mounted) return;
    setState(
      () =>
          _drag = _dragStart * (1 - kMotionFastCurve.transform(_settle.value)),
    );
  }

  @override
  void dispose() {
    _transform.removeListener(_onTransform);
    _transform.dispose();
    _settle.dispose();
    super.dispose();
  }

  void _toggleZoom(TapDownDetails details) {
    if (_scale > 1.05) {
      _transform.value = Matrix4.identity();
      return;
    }
    final p = details.localPosition;
    _transform.value = Matrix4.identity()
      ..translateByDouble(p.dx, p.dy, 0, 1)
      ..scaleByDouble(2.5, 2.5, 1, 1)
      ..translateByDouble(-p.dx, -p.dy, 0, 1);
  }

  void _onDragStart(DragStartDetails _) {
    _settle.stop();
    _dragStart = _drag;
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_scale > 1.05) return;
    setState(() => _drag = (_drag + d.delta.dy).clamp(-600.0, 600.0));
  }

  void _onDragEnd(DragEndDetails d) {
    if (_scale > 1.05) return;
    final velocity = d.velocity.pixelsPerSecond.dy;
    if (_drag.abs() > 110 || velocity.abs() > 750) {
      if (DesktopWindows.isTaskRoot(context)) {
        DesktopWindows.finish(context);
      } else {
        Navigator.of(context).maybePop();
      }
      return;
    }
    _dragStart = _drag;
    _settle.forward(from: 0);
  }

  Future<void> _save() async {
    final save = widget.onSave;
    if (save == null || _saving) return;
    setState(() => _saving = true);
    try {
      await _saveWithFeedback(context, save);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addSticker() async {
    final add = widget.onAddSticker;
    if (add == null || _addingSticker) return;
    setState(() => _addingSticker = true);
    try {
      await showStickerSaveFeedback(context, add);
    } finally {
      if (mounted) setState(() => _addingSticker = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = AppLayout.of(context) == AppLayout.desktop;
    final opacity = (1 - (_drag.abs() / 420)).clamp(0.25, 1.0);
    final scale = (1 - (_drag.abs() / 1800)).clamp(0.82, 1.0);
    Widget image = Image.memory(
      widget.bytes,
      fit: BoxFit.contain,
      gaplessPlayback: true,
    );
    if (widget.heroTag.isNotEmpty) {
      image = Hero(tag: widget.heroTag, child: image);
    }
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: opacity),
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: widget.title.isEmpty
            ? null
            : Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
        actions: [
          if (widget.onAddSticker != null)
            IconButton(
              tooltip: context.l10n.saveSticker,
              onPressed: _addingSticker ? null : () => unawaited(_addSticker()),
              icon: _addingSticker
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.add_reaction_outlined),
            ),
          if (widget.onSave != null)
            IconButton(
              tooltip: context.l10n.saveFile,
              onPressed: _saving ? null : () => unawaited(_save()),
              icon: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.download_rounded),
            ),
        ],
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTapDown: _toggleZoom,
        onDoubleTap: () {},
        onVerticalDragStart: desktop ? null : _onDragStart,
        onVerticalDragUpdate: desktop ? null : _onDragUpdate,
        onVerticalDragEnd: desktop ? null : _onDragEnd,
        child: Transform.translate(
          offset: Offset(0, _drag),
          child: Transform.scale(
            scale: scale,
            child: InteractiveViewer(
              transformationController: _transform,
              minScale: 1,
              maxScale: 5,
              panEnabled: _scale > 1.05,
              clipBehavior: Clip.none,
              child: Center(child: image),
            ),
          ),
        ),
      ),
    );
  }
}
