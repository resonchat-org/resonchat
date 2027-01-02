// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// File / image attachment inside a chat bubble (HTTP File Upload download).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/attachment_image.dart';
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
    this.metadata,
    this.colors,
  });

  final ChatMessage message;

  /// Width inside the bubble before its intrinsic content is measured.
  final double? availableWidth;

  /// Without an owning conversation key, no download is allowed.
  final String? chatKey;

  /// False in the media browser, where opening the page must not download
  /// every remote file in the conversation.
  final bool autoDownload;

  /// Timestamp and receipt inside a standalone file or voice bubble.
  final Widget? metadata;

  /// Bubble colours for a framed file row; null outside a bubble.
  final BubbleColors? colors;

  @override
  ConsumerState<MediaAttachment> createState() => _MediaAttachmentState();
}

class _MediaAttachmentState extends ConsumerState<MediaAttachment> {
  bool _busy = false;
  int _generation = 0;
  bool _tooBig = false;
  String? _error;
  AttachmentImage? _preview;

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
      _preview = null;
      unawaited(_loadImageBytes());
      unawaited(_maybeAutoDownload());
    } else if (oldWidget.message.localPath != m.localPath ||
        oldWidget.message.attachmentMime != m.attachmentMime) {
      _preview = null;
      unawaited(_loadImageBytes());
    }
  }

  Future<void> _loadImageBytes() async {
    if (!_hasLocal) {
      if (_preview != null) setState(() => _preview = null);
      return;
    }
    if (!m.attachmentMime.startsWith('image/')) return;
    final path = m.localPath;
    final preview = await AttachmentImage.load(
      path,
      mediaCacheFor(widget.chatKey),
    );
    if (!mounted || path != m.localPath) return;
    setState(() => _preview = preview);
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
    final preview = _preview;
    if (preview == null) return;
    final chatKey = widget.chatKey ?? m.conversationId;
    unawaited(
      openChatImage(context, m, preview, heroTag: _heroTag, chatKey: chatKey),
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
    final transferKey = (widget.chatKey ?? m.conversationId, m.eventId);
    final transfer = fileUploadProgressProvider(transferKey);
    final hasLocal = _hasLocal;
    final mime = m.attachmentMime;
    final image = mime.startsWith('image/');
    final video = mime.startsWith('video/');
    final audio = mime.startsWith('audio/');
    final visual = image || video;
    final name = m.attachmentName;
    final voice = audio && isVoiceRecordingName(name);

    if (hasLocal && visual) {
      final preview = _preview;
      return _withPreviewProgress(
        ref.watch(transfer),
        DecodeSizeBuilder(
          key: ValueKey((m.localPath, mime)),
          size: _previewBounds(context, widget.availableWidth).biggest,
          builder: (pixels) => MediaPreview(
            availableWidth: widget.availableWidth,
            cover: video
                ? VideoCover(m.localPath, mime, pixels, chatKey: widget.chatKey)
                : preview == null
                ? null
                : DisplayImage(preview.bytes, pixels),
            name: name,
            video: video,
            heroTag: video ? null : _heroTag,
            onOpen: video ? _openLocal : () => _openInApp(context),
            onErrorOpen: _openLocal,
          ),
        ),
      );
    }

    final metadata = widget.metadata == null
        ? null
        : ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.bottomEnd,
              child: widget.metadata!,
            ),
          );
    // Rebuild the player or file tile only when a transfer starts or ends.
    // Byte updates belong to the progress line, not to the waveform.
    final uploading =
        !visual &&
        _error == null &&
        ref.watch(transfer.select((value) => value != null));
    final upload = uploading
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: _UploadLine(
                  transferKey: transferKey,
                  color:
                      widget.colors?.bubbleLink ??
                      Theme.of(context).colorScheme.primary,
                ),
              ),
              if (metadata != null) const SizedBox(width: 10),
              ?metadata,
            ],
          )
        : null;

    if (hasLocal && voice) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          VoiceMessageTile(
            message: m,
            chatKey: widget.chatKey ?? m.conversationId,
            colors: widget.colors,
          ),
          ?(upload ?? metadata),
        ],
      );
    }

    final (label, icon) = voice
        ? (l10n.voiceMessage, Icons.mic)
        : audio
        ? (name.isEmpty ? l10n.audio : name, Icons.audio_file_outlined)
        : (
            name.isEmpty ? l10n.file : name,
            video ? Icons.videocam_outlined : Icons.insert_drive_file_outlined,
          );
    final row = _FileRow(
      name: label,
      icon: icon,
      busy: !hasLocal && _busy,
      error: _error,
      subtitle: hasLocal
          ? (kIsWeb ? l10n.saveFile : l10n.tapToOpen)
          : (_tooBig ? l10n.autoDownloadSizeExceeded : l10n.tapToDownload),
      onTap: hasLocal
          ? _openLocal
          : _busy
          ? null
          : () => _download(),
      upload: upload,
      metadata: uploading ? null : metadata,
      colors: widget.colors,
    );
    return visual ? _withPreviewProgress(ref.watch(transfer), row) : row;
  }

  /// Image and video previews have no text row for inline upload progress.
  Widget _withPreviewProgress(FileUploadProgress? progress, Widget child) {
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

/// A short, fixed-width track keeps the filename and receipt still as the
/// percentage gains digits. The parent can shrink it for narrow bubbles.
class _UploadLine extends ConsumerWidget {
  const _UploadLine({required this.transferKey, required this.color});

  final (String, String) transferKey;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(fileUploadProgressProvider(transferKey));
    if (progress == null) return const SizedBox.shrink();
    final fraction = progress.fraction;
    final percent = progress.total > 0 ? '${(fraction * 100).round()}%' : null;
    return SizedBox(
      width: 120,
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: fraction),
              duration: motionDuration(context, kMotionFast),
              curve: motionCurve(context, kMotionFastCurve),
              builder: (context, value, _) => LinearProgressIndicator(
                value: percent == null ? null : value,
                semanticsLabel: context.l10n.uploadingAttachment,
                semanticsValue: percent,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
                trackGap: 0,
                stopIndicatorRadius: 0,
                color: color,
                backgroundColor: color.withValues(alpha: 0.16),
              ),
            ),
          ),
          if (percent != null) ...[
            const SizedBox(width: 6),
            Flexible(
              flex: 2,
              child: ExcludeSemantics(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    // Figure spaces reserve the width of all three digits.
                    percent.padRight(4, '\u2007'),
                    maxLines: 1,
                    softWrap: false,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: color,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.name,
    required this.busy,
    required this.error,
    this.upload,
    this.subtitle,
    this.onTap,
    this.icon = Icons.insert_drive_file_outlined,
    this.metadata,
    this.colors,
  });

  final String name;
  final bool busy;
  final String? error;
  final String? subtitle;
  final VoidCallback? onTap;
  final IconData icon;
  final Widget? upload;
  final Widget? metadata;
  final BubbleColors? colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tg = context.appColors;
    final titleColor = colors?.bubbleBody ?? tg.textPrimary;
    final metaColor = colors?.bubbleMeta ?? tg.textSecondary;
    final errorColor = colors?.bubbleError ?? scheme.error;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return Material(
      color: Colors.transparent,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: Colors.transparent,
        customBorder: shape,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 280,
            minHeight: kMinInteractiveDimension,
          ),
          child: IntrinsicHeight(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.center,
                  child: SizedBox.square(
                    dimension: 38,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: busy
                            ? SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: scheme.onPrimary,
                                ),
                              )
                            : Icon(icon, size: 20, color: scheme.onPrimary),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: titleColor,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            error!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: errorColor,
                            ),
                          ),
                        )
                      else if (upload != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: upload,
                        )
                      else if (subtitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: metaColor,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (metadata != null) ...[
                  const SizedBox(width: 10),
                  Align(
                    alignment: AlignmentDirectional.bottomEnd,
                    child: metadata,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
