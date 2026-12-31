// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// File / image attachment inside a chat bubble (HTTP File Upload download).

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/media/image.dart';
import 'package:resonchat/media/video_cover.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/linux_cli_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/linux_cli_stub.dart';
import 'package:resonchat/platform/linux_cli_types.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';
import 'package:resonchat/ui_features/chat/media/media_viewer_page.dart';
import 'package:resonchat/ui_features/chat/media/upload_progress.dart';
import 'package:resonchat/ui_features/chat/media/voice_message.dart';

/// Local media previews and the download action for remote attachments.
class MediaAttachment extends ConsumerStatefulWidget {
  const MediaAttachment({
    super.key,
    required this.message,
    this.chatKey,
    this.availableWidth,
    this.autoDownload = true,
  });

  final ChatMessage message;

  /// Width inside the bubble before its intrinsic content is measured.
  final double? availableWidth;

  /// Without an owning conversation key, no download is allowed.
  final String? chatKey;

  /// False in the media browser, where opening the page must not download
  /// every remote file in the conversation.
  final bool autoDownload;

  @override
  ConsumerState<MediaAttachment> createState() => _MediaAttachmentState();
}

class _MediaAttachmentState extends ConsumerState<MediaAttachment> {
  bool _busy = false;
  int _generation = 0;
  bool _tooBig = false;
  String? _error;
  Uint8List? _imageBytes;

  ChatMessage get m => widget.message;

  bool get _hasLocal => mediaStore.existsSync(m.localPath);

  @override
  void initState() {
    super.initState();
    unawaited(_loadImageBytes());
    unawaited(_maybeAutoDownload());
  }

  @override
  void didUpdateWidget(covariant MediaAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatKey != widget.chatKey ||
        oldWidget.message.id != m.id ||
        oldWidget.message.mediaUrl != m.mediaUrl ||
        oldWidget.message.sender != m.sender ||
        oldWidget.autoDownload != widget.autoDownload) {
      _generation++;
      _busy = _tooBig = false;
      _error = null;
      _imageBytes = null;
      unawaited(_loadImageBytes());
      unawaited(_maybeAutoDownload());
    } else if (oldWidget.message.localPath != m.localPath ||
        oldWidget.message.attachmentMime != m.attachmentMime) {
      _imageBytes = null;
      unawaited(_loadImageBytes());
    }
  }

  Future<void> _loadImageBytes() async {
    if (!_hasLocal) {
      if (_imageBytes != null) setState(() => _imageBytes = null);
      return;
    }
    if (!m.attachmentMime.startsWith('image/')) return;
    final path = m.localPath;
    final bytes = await mediaStore.readBytes(path);
    if (!mounted || path != m.localPath) return;
    setState(() => _imageBytes = bytes);
  }

  Future<void> _maybeAutoDownload() async {
    if (!widget.autoDownload || _hasLocal || m.mediaUrl.isEmpty) return;
    final generation = _generation;
    final preview = await automaticMediaPreview(widget.chatKey, m);
    if (!mounted ||
        generation != _generation ||
        preview == null ||
        m.retracted) {
      return;
    }
    await _download(maxBytes: preview.maxBytes, authorized: preview.timeline);
  }

  Future<void> _download({int? maxBytes, Timeline? authorized}) async {
    final generation = _generation;
    if (_busy || m.mediaUrl.isEmpty || _hasLocal) return;
    setState(() {
      _busy = true;
      _error = null;
      _tooBig = false;
    });
    try {
      final key = widget.chatKey;
      if (key == null || key.isEmpty) {
        throw StateError('No conversation for attachment');
      }
      await (authorized ?? timelineFor(key)).download(m, maxBytes: maxBytes);
      if (mounted && generation == _generation) await _loadImageBytes();
    } on DownloadTooLarge {
      if (mounted && generation == _generation) setState(() => _tooBig = true);
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = '$e');
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  String get _heroTag =>
      'media-image:${widget.chatKey ?? m.conversationId}:${m.id}';

  void _openInApp(BuildContext context) {
    final bytes = _imageBytes;
    if (bytes == null) return;
    final chatKey = widget.chatKey ?? m.conversationId;
    unawaited(
      openChatImage(context, m, bytes, heroTag: _heroTag, chatKey: chatKey),
    );
  }

  Future<void> _openLocal() async {
    if (!_hasLocal) return;
    final message = m;
    if (kIsWeb) return saveMessageFile(context, message);
    try {
      await ensureLinuxXdgOpen();
    } on MissingLinuxCli catch (e) {
      if (!mounted) return;
      AppNotice.of(context).error(context.l10n.linuxCliMissing(e.toolsJoined));
      return;
    }
    final OpenResult result;
    try {
      result = await OpenFilex.open(
        await mediaStore.forViewer(message.localPath, message.mediaName),
      );
    } catch (_) {
      if (mounted) {
        AppNotice.of(context).error(context.l10n.fileOpenFailed);
      }
      return;
    }
    if (!mounted) return;
    if (result.type != ResultType.done) {
      AppNotice.of(context).error(
        result.message.isNotEmpty
            ? result.message
            : context.l10n.fileOpenFailed,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final progress = ref.watch(
      fileUploadProgressProvider((
        widget.chatKey ?? m.conversationId,
        m.eventId,
      )),
    );
    final hasLocal = _hasLocal;
    final mime = m.attachmentMime;
    final image = mime.startsWith('image/');
    final video = mime.startsWith('video/');
    final audio = mime.startsWith('audio/');
    final name = audio ? l10n.voiceMessage : m.attachmentName;

    if (hasLocal && (video || image)) {
      final bytes = _imageBytes;
      return _withUploadProgress(
        progress,
        DecodeSizeBuilder(
          key: ValueKey((m.localPath, mime)),
          size: _previewBounds(context, widget.availableWidth).biggest,
          builder: (pixels) => MediaPreview(
            availableWidth: widget.availableWidth,
            cover: video
                ? VideoCover(m.localPath, mime, pixels)
                : bytes == null
                ? null
                : DisplayImage(bytes, pixels),
            name: name,
            video: video,
            heroTag: video ? null : _heroTag,
            onOpen: video ? _openLocal : () => _openInApp(context),
            onErrorOpen: _openLocal,
          ),
        ),
      );
    }

    if (hasLocal && audio) {
      return _withUploadProgress(
        progress,
        VoiceMessageTile(
          message: m,
          chatKey: widget.chatKey ?? m.conversationId,
        ),
      );
    }

    if (hasLocal) {
      return _withUploadProgress(
        progress,
        _FileRow(
          name: name,
          busy: false,
          error: _error,
          subtitle: kIsWeb ? l10n.saveFile : l10n.tapToOpen,
          onTap: _openLocal,
        ),
      );
    }

    return _withUploadProgress(
      progress,
      _FileRow(
        name: name.isEmpty ? l10n.file : name,
        busy: _busy,
        error: _error,
        subtitle: _tooBig ? l10n.autoDownloadSizeExceeded : l10n.tapToDownload,
        onTap: _busy ? null : () => _download(),
        icon: video
            ? Icons.videocam_outlined
            : audio
            ? Icons.mic
            : Icons.insert_drive_file_outlined,
      ),
    );
  }

  /// Determinate bar and percent across the bottom of the file, the same
  /// idea as Gajim's preview progress (`progress / total` and "42 %").
  Widget _withUploadProgress(FileUploadProgress? progress, Widget child) {
    if (progress == null) return child;
    final percent = (progress.fraction * 100).round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          child,
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ColoredBox(
              color: const Color(0xCC000000),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: LinearProgressIndicator(
                        value: progress.total <= 0 ? null : progress.fraction,
                        minHeight: 4,
                        color: Colors.white,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$percent %',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

BoxConstraints _previewBounds(BuildContext context, double? availableWidth) {
  final screen = MediaQuery.sizeOf(context);
  final side = math.min(400.0, availableWidth ?? screen.width * .84);
  final height = math.min(side, screen.height * .56);
  return BoxConstraints(
    minWidth: math.min(side, 112),
    minHeight: math.min(height, 80),
    maxWidth: side,
    maxHeight: height,
  );
}

/// Images and video covers share the same bounds and hover controls.
class MediaPreview extends StatefulWidget {
  const MediaPreview({
    super.key,
    required this.cover,
    required this.name,
    required this.video,
    required this.onOpen,
    this.onErrorOpen,
    this.availableWidth,
    this.heroTag,
  });

  final ImageProvider? cover;
  final String name;
  final bool video;
  final VoidCallback onOpen;
  final VoidCallback? onErrorOpen;
  final double? availableWidth;
  final String? heroTag;

  @override
  State<MediaPreview> createState() => _MediaPreviewState();
}

class _MediaPreviewState extends State<MediaPreview> {
  bool _hasFrame = false;

  @override
  Widget build(BuildContext context) {
    final bounds = _previewBounds(context, widget.availableWidth);
    final side = bounds.maxWidth;
    final height = bounds.maxHeight;
    final placeholderSize = Size(side, math.min(height, side * 9 / 16));
    final placeholder = SizedBox.fromSize(size: placeholderSize);
    Widget surface(Widget child, {bool failed = false}) {
      final tag = widget.heroTag;
      return _PreviewSurface(
        name: widget.name,
        video: widget.video,
        onOpen: failed ? widget.onErrorOpen ?? widget.onOpen : widget.onOpen,
        child: _PreviewBounds(
          constraints: bounds,
          child: tag == null || failed ? child : Hero(tag: tag, child: child),
        ),
      );
    }

    final provider = widget.cover;
    return Align(
      widthFactor: 1,
      heightFactor: 1,
      child: provider == null
          ? surface(
              SizedBox.fromSize(
                size: placeholderSize,
                child: const Icon(Icons.image_outlined),
              ),
              failed: true,
            )
          : Image(
              image: provider,
              gaplessPlayback: true,
              fit: BoxFit.contain,
              frameBuilder: (_, child, frame, _) {
                // On a size change Flutter resets the frame number but keeps
                // painting the previous image until its replacement arrives.
                if (frame != null) _hasFrame = true;
                return surface(_hasFrame ? child : placeholder);
              },
              errorBuilder: (_, _, _) => surface(
                widget.video
                    ? placeholder
                    : SizedBox.fromSize(
                        size: placeholderSize,
                        child: const Icon(Icons.broken_image_outlined),
                      ),
                failed: true,
              ),
            ),
    );
  }
}

// IntrinsicWidth in the bubble asks for width before layout. Include the
// height cap in that measurement so portrait media doesn't leave side gutters.
class _PreviewBounds extends ConstrainedBox {
  _PreviewBounds({required super.constraints, required super.child});

  @override
  RenderConstrainedBox createRenderObject(BuildContext context) =>
      _RenderPreviewBounds(additionalConstraints: constraints);
}

class _RenderPreviewBounds extends RenderConstrainedBox {
  _RenderPreviewBounds({required super.additionalConstraints});

  @override
  double computeMaxIntrinsicWidth(double height) =>
      child!.getDryLayout(additionalConstraints).width;
}

class _PreviewSurface extends StatefulWidget {
  const _PreviewSurface({
    required this.child,
    required this.name,
    required this.video,
    required this.onOpen,
  });
  final Widget child;
  final String name;
  final bool video;
  final VoidCallback onOpen;

  @override
  State<_PreviewSurface> createState() => _PreviewSurfaceState();
}

class _PreviewSurfaceState extends State<_PreviewSurface> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l = context.l10n;
    final tooltip = TooltipTheme.of(context);
    final decoration = tooltip.decoration;
    final foreground = tooltip.textStyle?.color ?? colors.onInverseSurface;
    final background = decoration is BoxDecoration ? decoration.color : null;
    return Semantics(
      button: true,
      label:
          '${widget.video ? l.previewVideo : l.stickerModeImage} ${widget.name}'
              .trim(),
      hint: widget.video && kIsWeb ? l.saveFile : l.tapToOpen,
      onTap: widget.onOpen,
      excludeSemantics: true,
      child: Material(
        color: widget.video
            ? colors.surfaceContainerHighest
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppDimens.controlRadius),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          alignment: Alignment.center,
          children: [
            widget.child,
            if (widget.video)
              Positioned.fill(
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.scrim.withValues(alpha: .62),
                    ),
                    child: const SizedBox.square(
                      dimension: kMinInteractiveDimension,
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 32,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            if (widget.name.isNotEmpty)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: _hovered ? 0 : 1),
                  duration: motionDuration(context, kMotionFast),
                  curve: motionCurve(context, kMotionFastCurve),
                  builder: (_, offset, child) => offset == 1
                      ? const SizedBox.shrink()
                      : FractionalTranslation(
                          translation: Offset(0, offset),
                          child: child,
                        ),
                  child: ColoredBox(
                    color: background ?? colors.inverseSurface,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        widget.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: foreground,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onHover: widget.name.isEmpty
                      ? null
                      : (value) => setState(() => _hovered = value),
                  onTap: widget.onOpen,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.name,
    required this.busy,
    required this.error,
    this.subtitle,
    this.onTap,
    this.icon = Icons.insert_drive_file_outlined,
  });

  final String name;
  final bool busy;
  final String? error;
  final String? subtitle;
  final VoidCallback? onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    return Material(
      color: Colors.transparent,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: shape,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 240,
            minHeight: kMinInteractiveDimension,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(icon, color: tg.textSecondary),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge
                          ?.copyWith(color: tg.textPrimary),
                    ),
                    if (error != null)
                      Text(
                        error!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      )
                    else if (subtitle != null)
                      Text(
                        subtitle!,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: tg.textSecondary),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
