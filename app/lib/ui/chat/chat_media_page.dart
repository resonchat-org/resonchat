// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared media browser for one conversation (monocles MediaBrowserActivity):
// a gallery of photos + a list of files / voice messages.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/message_links.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/ui/chat/media_attachment.dart';
import 'package:resonchat/ui/chat/media_viewer_page.dart';
import 'package:resonchat/ui/motion.dart';
import 'package:resonchat/ui/theme.dart';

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
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.sharedMedia),
          bottom: TabBar(
            labelColor: onBar,
            unselectedLabelColor: onBar.withValues(alpha: 0.7),
            indicatorColor: onBar,
            tabs: [
              Tab(text: l10n.mediaTab),
              Tab(text: l10n.filesTab),
              Tab(text: l10n.linksTab),
            ],
          ),
        ),
        body: StreamBuilder<List<ChatMessage>>(
          stream: stream,
          builder: (context, snapshot) {
            final all = snapshot.data ?? const <ChatMessage>[];
            final media = all
                .where(
                  (m) =>
                      !m.retracted &&
                      (m.mediaUrl.isNotEmpty || m.localPath.isNotEmpty),
                )
                .toList()
                .reversed
                .toList(growable: false);
            final images = media
                .where((m) {
                  final name = m.localPath.isNotEmpty
                      ? m.localPath
                      : m.mediaName;
                  return isImageMime(m.mediaMime, name);
                })
                .toList(growable: false);
            final files = media
                .where((m) {
                  final name = m.localPath.isNotEmpty
                      ? m.localPath
                      : m.mediaName;
                  return !isImageMime(m.mediaMime, name);
                })
                .toList(growable: false);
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
                    ? Center(child: Text(l10n.noSharedMedia))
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
                    ? Center(child: Text(l10n.noSharedMedia))
                    : ListView.separated(
                        itemCount: files.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          color: context.appColors.separator,
                        ),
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
                    ? Center(child: Text(l10n.noSharedLinks))
                    : ListView.separated(
                        itemCount: links.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          color: context.appColors.separator,
                        ),
                        itemBuilder: (context, index) {
                          final url = links[index];
                          return ListTile(
                            leading: const Icon(Icons.link),
                            title: Text(
                              url,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => launchUrl(
                              Uri.parse(url),
                              mode: LaunchMode.externalApplication,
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
  Uint8List? _bytes;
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
    if (oldWidget.message.localPath != widget.message.localPath) {
      unawaited(_loadLocal());
    }
  }

  Future<void> _loadLocal() async {
    final path = widget.message.localPath;
    if (!mediaStore.existsSync(path)) {
      if (_bytes != null && mounted) setState(() => _bytes = null);
      return;
    }
    final bytes = await mediaStore.readBytes(path);
    if (!mounted) return;
    setState(() => _bytes = bytes);
  }

  Future<void> _open() async {
    final bytes = _bytes;
    if (bytes != null) {
      final m = widget.message;
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      await Navigator.of(context).push(
        PageRouteBuilder<void>(
          transitionDuration: reduceMotion ? Duration.zero : kMotionSlow,
          reverseTransitionDuration: reduceMotion ? Duration.zero : kMotionBase,
          pageBuilder: (_, _, _) => MediaViewerPage(
            bytes: bytes,
            title: m.mediaName,
            onSave: () => mediaStore.copyToPublic(
              m.localPath,
              mime: m.mediaMime,
              preferredName: m.mediaName.isNotEmpty ? m.mediaName : 'image',
            ),
          ),
          transitionsBuilder: (_, animation, _, child) => FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: kMotionEnter,
              reverseCurve: kMotionExit,
            ),
            child: child,
          ),
        ),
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
      await _loadLocal();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = _bytes;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: InkWell(
        onTap: _open,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (bytes != null)
              Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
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
