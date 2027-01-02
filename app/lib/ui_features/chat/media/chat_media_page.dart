// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared media browser for one conversation (monocles MediaBrowserActivity):
// a gallery of photos + a list of files / voice messages.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/message_links.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/attachment_image.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chat/media/media_attachment.dart';
import 'package:resonchat/ui_features/chat/media/media_viewer_page.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';

class ChatMediaPage extends ConsumerWidget {
  const ChatMediaPage({super.key, required this.chatJid, this.messagesStream});

  final String chatJid;

  /// Tests inject a fixed transcript stream; production watches the timeline.
  final Stream<List<ChatMessage>>? messagesStream;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final stream = messagesStream ?? timelineFor(chatJid).watch();
    final onBar =
        Theme.of(context).appBarTheme.foregroundColor ??
        Theme.of(context).colorScheme.onPrimary;
    return DefaultTabController(
      animationDuration: tabSwitchDuration(context),
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: DesktopWindows.isTaskRoot(context) ? 0 : null,
          title: DesktopWindows.isTaskRoot(context)
              ? null
              : Text(l10n.sharedMedia),
          bottom: TabBar(
            labelColor: onBar,
            unselectedLabelColor: onBar.withValues(alpha: 0.7),
            indicatorColor: onBar,
            tabs: [
              Tab(text: l10n.media),
              Tab(text: l10n.files),
              Tab(text: l10n.links),
            ],
          ),
        ),
        body: StreamBuilder<List<ChatMessage>>(
          stream: stream,
          builder: (context, snapshot) {
            final all = snapshot.data ?? const <ChatMessage>[];
            final images = <ChatMessage>[];
            final files = <ChatMessage>[];
            for (final m in all.reversed) {
              if (m.retracted || (m.mediaUrl.isEmpty && m.localPath.isEmpty)) {
                continue;
              }
              final group = m.attachmentMime.startsWith('image/')
                  ? images
                  : files;
              group.add(m);
            }
            final links = extractMessageLinks(
              all.where((m) => !m.retracted).map((m) => m.body),
            );

            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return TabBarView(
              children: [
                images.isEmpty
                    ? ExpressiveEmptyState(
                        icon: Icons.image_outlined,
                        title: l10n.noSharedMedia,
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.all(2),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              mainAxisSpacing: 2,
                              crossAxisSpacing: 2,
                            ),
                        itemCount: images.length,
                        itemBuilder: (context, index) => _ImageThumb(
                          key: ValueKey(
                            '${images[index].id}:${images[index].localPath}',
                          ),
                          message: images[index],
                          chatKey: chatJid,
                        ),
                      ),
                files.isEmpty
                    ? ExpressiveEmptyState(
                        icon: Icons.folder_outlined,
                        title: l10n.noSharedMedia,
                      )
                    : ListView.builder(
                        itemCount: files.length,
                        itemBuilder: (context, index) {
                          final m = files[index];
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                MediaAttachment(
                                  message: m,
                                  chatKey: chatJid,
                                  autoDownload: false,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${m.timestamp.year}-${m.timestamp.month.toString().padLeft(2, '0')}-${m.timestamp.day.toString().padLeft(2, '0')} '
                                  '${m.timestamp.hour.toString().padLeft(2, '0')}:${m.timestamp.minute.toString().padLeft(2, '0')}',
                                  style: context.appText.caption,
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                links.isEmpty
                    ? ExpressiveEmptyState(
                        icon: Icons.link_outlined,
                        title: l10n.noSharedLinks,
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(top: 4, bottom: 24),
                        itemCount: links.length,
                        itemBuilder: (context, index) {
                          final url = links[index];
                          return ExpressiveCard(
                            margin: const EdgeInsets.fromLTRB(12, 3, 12, 3),
                            padding: EdgeInsets.zero,
                            child: ListTile(
                              leading: const Icon(Icons.link),
                              title: Text(
                                url,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => activateMessageLink(context, url),
                            ),
                          );
                        },
                      ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ImageThumb extends StatefulWidget {
  const _ImageThumb({super.key, required this.message, required this.chatKey});

  final ChatMessage message;
  final String chatKey;

  @override
  State<_ImageThumb> createState() => _ImageThumbState();
}

class _ImageThumbState extends State<_ImageThumb> {
  AttachmentImage? _preview;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLocal());
  }

  @override
  void didUpdateWidget(covariant _ImageThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatKey != widget.chatKey ||
        oldWidget.message.id != widget.message.id ||
        oldWidget.message.localPath != widget.message.localPath) {
      _preview = null;
      _error = null;
      _busy = false;
      unawaited(_loadLocal());
    }
  }

  Future<void> _loadLocal() async {
    final path = widget.message.localPath;
    if (!mediaStore.existsSync(path)) {
      if (_preview != null && mounted) setState(() => _preview = null);
      return;
    }
    final preview = await AttachmentImage.load(
      path,
      mediaCacheFor(widget.chatKey),
      animate: false,
    );
    if (!mounted || path != widget.message.localPath) return;
    setState(() => _preview = preview);
  }

  Future<void> _open() async {
    final preview = _preview;
    if (preview != null) {
      await openChatImage(
        context,
        widget.message,
        preview,
        chatKey: widget.chatKey,
      );
      return;
    }
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await timelineFor(widget.chatKey).download(widget.message);
      if (mounted) await _loadLocal();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = _preview;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: InkWell(
        onTap: _open,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (preview != null)
              AdaptiveImage(
                preview.bytes,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(
                  Icons.broken_image_outlined,
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              Center(
                child: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _error != null
                            ? Icons.error_outline
                            : Icons.download_rounded,
                        color: _error != null
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
