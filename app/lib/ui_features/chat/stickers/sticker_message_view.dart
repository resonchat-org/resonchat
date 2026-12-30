// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Inline Matrix or XMPP sticker in a message bubble. Drawn without the rectangular
// attachment card: a sticker is a picture with a text fallback when it cannot
// be fetched or decoded.

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

/// Matrix resolves MXC attachments through the SDK. XMPP validates pack metadata.
bool canDisplaySticker(
  ChatMessage message,
  StickerMessageMeta meta,
  Uint8List bytes,
) {
  if (bytes.isEmpty) return false;
  if (message.mediaUrl.startsWith('mxc://')) {
    return stickerImageHeader(bytes) != null;
  }
  // An outgoing sticker is cached locally before its HTTP upload finishes.
  // That local copy does not need a remote source to be displayable.
  if (message.localPath.isNotEmpty && message.mediaUrl.isEmpty) {
    return stickerImageHeader(bytes) != null;
  }
  final item = stickerItemForMessageMeta(
    meta,
    sources: [
      if (message.mediaUrl.isNotEmpty)
        message.mediaUrl
      else
        'https://local.invalid/sticker',
    ],
  );
  return isSafeToDisplay(StickerCandidate(item: item, bytes: bytes));
}

class StickerMessageView extends StatefulWidget {
  const StickerMessageView({
    super.key,
    required this.message,
    required this.chatKey,
  });

  final ChatMessage message;
  final String? chatKey;

  @override
  State<StickerMessageView> createState() => _StickerMessageViewState();
}

class _StickerMessageViewState extends State<StickerMessageView> {
  Uint8List? _bytes;
  bool _decodable = false;
  bool _loading = false;
  bool _error = false;
  int _generation = 0;

  StickerMessageMeta get _meta =>
      StickerMessageMeta.parse(widget.message.mediaName) ??
      const StickerMessageMeta();

  @override
  void initState() {
    super.initState();
    unawaited(Future<void>.microtask(_load));
  }

  @override
  void didUpdateWidget(covariant StickerMessageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatKey != widget.chatKey ||
        oldWidget.message.sender != widget.message.sender ||
        oldWidget.message.id != widget.message.id ||
        oldWidget.message.localPath != widget.message.localPath ||
        oldWidget.message.mediaUrl != widget.message.mediaUrl ||
        oldWidget.message.mediaName != widget.message.mediaName) {
      _generation++;
      _loading = false;
      _decodable = false;
      _bytes = null;
      _error = false;
      unawaited(Future<void>.microtask(_load));
    }
  }

  Future<void> _load({bool manual = false}) async {
    if (!mounted || _loading) return;
    final generation = _generation;
    final message = widget.message;
    final key = widget.chatKey;
    bool current() => mounted && generation == _generation;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      if (mediaStore.existsSync(message.localPath)) {
        final bytes = await mediaStore.readBytes(message.localPath);
        if (!current()) return;
        if (bytes != null && bytes.isNotEmpty) {
          _bytes = bytes;
          _decodable = canDisplaySticker(message, _meta, bytes);
          return;
        }
      }
      if (key == null ||
          key.isEmpty ||
          message.mediaUrl.isEmpty ||
          message.retracted) {
        return;
      }
      if (manual) {
        await timelineFor(key).download(message);
      } else {
        final preview = await automaticMediaPreview(key, message);
        if (!current() || preview == null) return;
        await preview.timeline.download(message, maxBytes: preview.maxBytes);
      }
      // The timeline publishes the downloaded path through didUpdateWidget.
    } catch (_) {
      if (current()) _error = true;
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = _meta;
    final bytes = _bytes;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fallback = meta.description.trim().isNotEmpty
        ? meta.description.trim()
        : '🖼';
    final decodable = bytes != null && _decodable;
    const size = AppDimens.stickerInlineSide;
    final header = decodable ? stickerImageHeader(bytes) : null;
    final imageSize = header == null
        ? null
        : header.width >= header.height
        ? Size(size, size * header.height / header.width)
        : Size(size * header.width / header.height, size);
    final pixels = imageSize == null
        ? 0
        : (imageSize.longestSide * MediaQuery.devicePixelRatioOf(context))
              .ceil();

    Widget fallbackText({required bool busy}) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  fallback,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.displaySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (busy)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else if (bytes == null &&
                  widget.chatKey != null &&
                  widget.message.mediaUrl.isNotEmpty)
                IconButton(
                  tooltip: _error
                      ? context.l10n.stickerLoadFailed
                      : context.l10n.tapToDownload,
                  onPressed: () => _load(manual: true),
                  icon: Icon(_error ? Icons.refresh : Icons.download_outlined),
                ),
            ],
          ),
        ),
      );
    }

    final image = imageSize == null
        ? fallbackText(busy: _loading)
        : SizedBox(
            width: imageSize.width,
            height: imageSize.height,
            child: Image(
              image: ResizeImage(
                MemoryImage(bytes!),
                width: pixels,
                height: pixels,
                policy: ResizeImagePolicy.fit,
              ),
              width: imageSize.width,
              height: imageSize.height,
              fit: BoxFit.fill,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => fallbackText(busy: false),
            ),
          );

    return Semantics(
      label: meta.description.isEmpty
          ? context.l10n.stickers
          : meta.description,
      image: decodable,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppDimens.stickerRadius),
        clipBehavior: Clip.antiAlias,
        child: image,
      ),
    );
  }
}
