// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Full-screen image viewer. Telegram-style: Hero from the bubble, pinch and
// double-tap zoom, drag down (or back) to dismiss, with a save action.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/attachment_image.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/save_destination.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/widgets/zoomable_image.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chat/stickers/message_sticker_actions.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_album_dialogs.dart';

Future<void> openChatImage(
  BuildContext context,
  ChatMessage m,
  AttachmentImage preview, {
  String heroTag = '',
  required String chatKey,
}) async {
  final bytes = preview.original
      ? preview.bytes
      : await mediaStore.readBytes(m.localPath);
  if (!context.mounted) return;
  if (bytes == null) {
    AppNotice.of(context).error(context.l10n.fileOpenFailed);
    return;
  }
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
  return Navigator.of(context).push<void>(AppPageRoute<void>(builder: viewer));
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
    AppNotice.of(context)
        .info(kIsWeb ? l10n.downloadStarted : l10n.savedToPath(path));
  } on SaveCancelled {
    return;
  } catch (e) {
    if (!context.mounted) return;
    AppNotice.of(context).error(l10n.fileSaveFailed('$e'));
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

  /// Returns the saved path (shown in a notice); throws on failure.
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
  bool _zoomed = false;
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
    if ((s > 1.05) != _zoomed) {
      setState(() => _zoomed = s > 1.05);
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
    if (_zoomed) {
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
    if (_zoomed) return;
    setState(() => _drag = (_drag + d.delta.dy).clamp(-600.0, 600.0));
  }

  void _dismiss() {
    if (DesktopWindows.isTaskRoot(context)) {
      DesktopWindows.finish(context);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _onDragEnd(DragEndDetails d) {
    if (_zoomed) return;
    final velocity = d.velocity.pixelsPerSecond.dy;
    if (_drag.abs() > 110 || velocity.abs() > 750) {
      _dismiss();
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
    final desktop = AppLayout.isDesktop;
    final opacity = (1 - (_drag.abs() / 420)).clamp(0.25, 1.0);
    final scale = (1 - (_drag.abs() / 1800)).clamp(0.82, 1.0);
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: opacity),
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        // The app bar theme supplies dark icon themes; block it so both the
        // leading back button and actions stay white on the photo viewer.
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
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
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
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
                child: ZoomableImage(
                  onDismiss: _dismiss,
                  transformationController: _transform,
                  panEnabled: _zoomed,
                  clipBehavior: Clip.none,
                  bytes: widget.bytes,
                  heroTag: widget.heroTag,
                ),
              ),
            ),
          ),
          const Positioned(top: 0, left: 0, right: 0, child: _ViewerTopScrim()),
        ],
      ),
    );
  }
}

/// Darkens the toolbar area so the white title and action icons stay legible
/// over bright or busy parts of the photo. The scrim ends where the toolbar
/// does and then fades out, keeping the photo itself unobstructed.
class _ViewerTopScrim extends StatelessWidget {
  const _ViewerTopScrim();

  static const _fadeHeight = 72.0;

  @override
  Widget build(BuildContext context) {
    final barHeight =
        MediaQuery.paddingOf(context).top +
        (Theme.of(context).appBarTheme.toolbarHeight ?? kToolbarHeight);
    final height = barHeight + _fadeHeight;
    final scrim = Colors.black.withValues(alpha: 0.66);
    return SizedBox(
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [scrim, scrim, scrim.withValues(alpha: 0)],
            stops: [0, barHeight / height, 1],
          ),
        ),
      ),
    );
  }
}
