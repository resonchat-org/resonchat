// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Blog attachment loading, viewing and downloading. Remote media goes through
// the account's app HTTP stack (SOCKS5 aware) and the same preview size limit
// as chat attachments.

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_features/zoomable_image.dart';

typedef BlogImageKey = ({String accountId, String url});

final blogImageBytesProvider = FutureProvider.autoDispose
    .family<Uint8List, BlogImageKey>((ref, key) async {
      final session = accountHub.session(key.accountId);
      if (session is! XmppSession) {
        throw StateError('blog image account is not available');
      }
      final maxBytes = await loadPreviewMaxFileSize();
      return session.xmpp.httpFiles.fetchBytes(key.url, maxBytes: maxBytes);
    });

class BlogImage extends ConsumerWidget {
  const BlogImage({
    super.key,
    required this.accountId,
    required this.url,
    this.height = 180,
    this.onTap,
  });

  final String accountId;
  final String url;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final key = (accountId: accountId, url: url);
    final bytes = ref.watch(blogImageBytesProvider(key));
    final child = bytes.when(
      data: (data) => Image.memory(
        data,
        height: height,
        width: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _placeholder(context),
      ),
      loading: () => SizedBox(
        height: height,
        child: const Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => _placeholder(context),
    );
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: bytes.hasValue
            ? () {
                final data = bytes.value;
                if (data == null) return;
                if (onTap != null) {
                  onTap!();
                } else {
                  showBlogImageViewer(context, data);
                }
              }
            : null,
        child: child,
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Center(
        child: Icon(
          Icons.broken_image_outlined,
          size: 36,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

Future<void> showBlogImageViewer(BuildContext context, Uint8List bytes) {
  final l10n = context.l10n;
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black,
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ZoomableImage(
            minScale: 0.5,
            onDismiss: () => Navigator.of(ctx).pop(),
            image: Image.memory(bytes, fit: BoxFit.contain),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: IconButton.filledTonal(
                  tooltip: l10n.close,
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

String blogAttachmentName(String url, String? mime) {
  final uri = Uri.tryParse(url);
  final segments = uri?.pathSegments ?? const <String>[];
  for (final raw in segments.reversed) {
    final name = Uri.decodeComponent(raw);
    if (name.isNotEmpty) return name;
  }
  final extension = switch ((mime ?? '').toLowerCase()) {
    'image/png' => '.png',
    'image/jpeg' => '.jpg',
    'image/gif' => '.gif',
    'image/webp' => '.webp',
    'video/mp4' => '.mp4',
    'application/pdf' => '.pdf',
    _ => '',
  };
  return 'attachment$extension';
}

Future<void> downloadBlogAttachment(
  BuildContext context,
  WidgetRef ref, {
  required String accountId,
  required String url,
  required String? mime,
  required String? attachmentType,
}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final session = accountHub.session(accountId);
  if (session is! XmppSession) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.noAccountReady)));
    return;
  }
  final name = blogAttachmentName(url, mime ?? attachmentType);
  try {
    final cached = await session.xmpp.httpFiles.downloadToCache(
      url,
      preferredName: name,
    );
    late final String path;
    try {
      path = await mediaStore.copyToPublic(
        cached.path,
        mime: mime ?? attachmentType ?? lookupMimeType(name),
        preferredName: name,
      );
    } finally {
      // This download has no message to own the private copy.
      await mediaStore.deletePath(cached.path);
    }
    if (!context.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(l10n.savedToPath(path))));
  } catch (e) {
    if (!context.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(l10n.fileSaveFailed('$e'))));
  }
}
