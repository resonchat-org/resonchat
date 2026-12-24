// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Inline XEP-0449 sticker in a message bubble. Drawn without the rectangular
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
import 'package:resonchat/protocols/xmpp/chat/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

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
    if (oldWidget.message.id != widget.message.id ||
        oldWidget.message.localPath != widget.message.localPath ||
        oldWidget.message.mediaUrl != widget.message.mediaUrl ||
        oldWidget.message.mediaName != widget.message.mediaName) {
      _generation++;
      _bytes = null;
      _error = false;
      unawaited(Future<void>.microtask(_load));
    }
  }

  Future<void> _load() async {
    final generation = _generation;
    final message = widget.message;
    if (message.localPath.isNotEmpty &&
        mediaStore.existsSync(message.localPath)) {
      final bytes = await mediaStore.readBytes(message.localPath);
      if (!mounted || generation != _generation) return;
      setState(() => _bytes = bytes);
      return;
    }
    if (message.mediaUrl.isEmpty) {
      if (mounted) setState(() => _error = true);
      return;
    }
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final key = widget.chatKey;
      if (key == null || key.isEmpty) throw StateError('No conversation');
      await timelineFor(key).download(message);
      if (!mounted || generation != _generation) return;
      // The timeline updates the row's localPath; the list rebuilds with a
      // fresh ChatMessage, and didUpdateWidget loads the bytes from disk.
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = true);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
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
    final sources = widget.message.mediaUrl.isNotEmpty
        ? <String>[widget.message.mediaUrl]
        : const <String>['https://local.invalid/sticker'];
    final item = stickerItemForMessageMeta(meta, sources: sources);
    final decodable =
        bytes != null &&
        bytes.isNotEmpty &&
        isSafeToDisplay(StickerCandidate(item: item, bytes: bytes));
    final size = AppDimens.stickerInlineSide;

    Widget fallbackText({required bool busy}) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                fallback,
                textAlign: TextAlign.center,
                style: theme.textTheme.displaySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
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
              else if (_error)
                Icon(
                  Icons.cloud_off_outlined,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                  semanticLabel: context.l10n.stickerLoadFailed,
                ),
            ],
          ),
        ),
      );
    }

    return Semantics(
      label: meta.description.isEmpty
          ? context.l10n.stickers
          : meta.description,
      image: decodable,
      child: SizedBox(
        width: size,
        height: size,
        child: decodable
            ? Image.memory(
                bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => fallbackText(busy: false),
              )
            : fallbackText(busy: _loading),
      ),
    );
  }
}
