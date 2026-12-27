// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/domain/messaging/chat_export.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/track_label.dart';
import 'package:resonchat/persistence/database.dart' show RecentMessageThread;
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chat/chat_media_page.dart';
import 'package:resonchat/ui_features/chat/chat_preferences.dart';
import 'package:resonchat/ui_features/chat/thread_identicon.dart';
import 'package:resonchat/ui_features/chats/xmpp/notify_mode_sheet.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/profile/chat_profile_sections.dart';
import 'package:resonchat/ui_features/security/xmpp/security_page.dart';
import 'package:resonchat/ui_features/security/xmpp/track_dialogs.dart';
import 'package:resonchat/ui_features/security/xmpp/track_presentation.dart';

/// Track summary + link to the encryption / fingerprint page.
class ChatEncryptionSection extends ConsumerWidget {
  const ChatEncryptionSection({
    super.key,
    required this.chatJid,
    this.showTrackPickerHint = true,
  });

  final String chatJid;

  /// When false (e.g. public MUC), still show the details link but omit the
  /// track tile that only applies to encryptable chats.
  final bool showTrackPickerHint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final track = ref.watch(chatTrackProvider(chatJid)).value;
    final live = ref.watch(
      conversationProvider(chatJid).select(
        (chat) => chat == null
            ? null
            : (isGroup: chat.isGroup, canEncrypt: chat.canEncrypt),
      ),
    );
    // Archived chats may have no live inbox entry. Wait for their stored
    // metadata before deciding whether to look up a contact or room members.
    final stored = live == null ? ref.watch(chatProvider(chatJid)) : null;
    final isGroup = live?.isGroup ?? stored?.value?.isGroup ?? false;
    final canEncrypt =
        live?.canEncrypt ??
        (stored?.hasValue == true &&
            (!isGroup || stored?.value?.mucPrivateNonAnonymous == true));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChatProfileSectionTitle(l10n.encryption),
        if (showTrackPickerHint && canEncrypt && track != null)
          ListTile(
            leading: Icon(
              track.icon,
              color: track == Track.none
                  ? colors.onSurfaceVariant
                  : colors.primary,
            ),
            title: Text(
              l10n.thisConversationTrack(track.localizedDescription(l10n)),
            ),
            subtitle: Text(
              protectionSentence(
                ref
                    .watch(
                      chatTrackResolutionProvider((chatJid, isGroup, track)),
                    )
                    .value,
                context,
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                showTrackPicker(context, ref, chatJid, isGroup: isGroup),
          ),
        ListTile(
          leading: const Icon(Icons.fingerprint),
          title: Text(l10n.encryptionDetails),
          subtitle: Text(l10n.fingerprintAndVerification),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => AppNavigator.of(context).openTaskForResult<void>(
            DesktopTask.security,
            (_) => SecurityPage(chatJid: chatJid),
          ),
        ),
      ],
    );
  }
}

final _recentThreads = FutureProvider.autoDispose
    .family<List<RecentMessageThread>, String>((ref, key) {
      ref.watch(conversationProvider(key).select((chat) => chat?.lastActivity));
      final chat = resolveChatKey(key);
      return chat.session.db.recentMessageThreads(chat.jid);
    });

/// Monocles "recent threads" list (≤5), opens chat locked to that thread.
class ChatRecentThreadsSection extends ConsumerWidget {
  const ChatRecentThreadsSection({super.key, required this.chatJid});

  final String chatJid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(showThreadFeatureProvider);
    if (!show) return const SizedBox.shrink();
    final threads = ref.watch(_recentThreads(chatJid)).value;
    if (threads == null || threads.isEmpty) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChatProfileSectionTitle(l10n.recentThreads),
        for (final t in threads)
          ListTile(
            leading: ThreadIdenticon(threadId: t.threadId, size: 28),
            title: Text(
              t.preview.trim().isEmpty ? t.threadId : t.preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () {
              openChat(
                context,
                chatJid,
                threadId: t.threadId,
                lockThread: true,
              );
            },
          ),
      ],
    );
  }
}

/// Load MAM + clear local transcript (server archive untouched).
class ChatHistoryActions extends StatelessWidget {
  const ChatHistoryActions({super.key, required this.chatJid});

  final String chatJid;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: Text(l10n.sharedMedia),
          subtitle: Text(l10n.sharedMediaSummary),
          onTap: () => AppNavigator.of(context).openTaskForResult<void>(
            DesktopTask.media,
            (_) => ChatMediaPage(chatJid: chatJid),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.history),
          title: Text(l10n.loadArchivedMessages),
          subtitle: Text(l10n.loadArchivedMessagesSummary),
          onTap: () => loadChatHistory(context, chatJid),
        ),
        ListTile(
          leading: const Icon(Icons.file_download_outlined),
          title: Text(l10n.exportChat),
          subtitle: Text(l10n.exportChatSummary),
          onTap: () => exportChatHistory(context, chatJid),
        ),
        ListTile(
          leading: Icon(Icons.delete_outline, color: tg.danger),
          title: Text(
            l10n.clearHistoryOnDevice,
            style: TextStyle(color: tg.danger),
          ),
          subtitle: Text(l10n.clearHistoryOnDeviceSummary),
          onTap: () => confirmClearChatHistory(context, chatJid),
        ),
      ],
    );
  }
}

String protectionSentence(TrackResolution? resolution, BuildContext context) {
  final l10n = context.l10n;
  if (resolution == null) return l10n.trackingChecking;
  final track = resolution.track;
  if (!resolution.canSend) {
    return l10n.selectedTrackBlocked(
      track.localizedDescription(l10n),
      resolution.blocked!.localizedConsequence(l10n),
    );
  }
  return switch (track) {
    Track.pq => l10n.protectedPq,
    Track.standard => l10n.protectedStandard,
    Track.none => l10n.protectedNone,
  };
}

Future<void> loadChatHistory(BuildContext context, String chatJid) async {
  final resolved = resolveChatKey(chatJid);
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  final chat = await resolved.session.db.getChat(resolved.jid);
  final count = await resolved.session.xmpp.fetchHistory(
    JID.fromString(resolved.jid),
    group: chat?.isGroup ?? false,
  );
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        count == null
            ? l10n.historyLoadFailed
            : l10n.loadedArchivedMessages(count),
      ),
    ),
  );
}

Future<void> confirmClearChatHistory(
  BuildContext context,
  String chatJid,
) async {
  final l10n = context.l10n;
  final confirmed = await showConfirmationDialog(
    context,
    title: l10n.clearHistoryTitle,
    body: l10n.clearHistoryBody,
    actionLabel: l10n.clear,
    destructive: true,
  );
  if (!confirmed || !context.mounted) return;
  final resolved = resolveChatKey(chatJid);
  final db = resolved.session.db;
  final bare = resolved.jid;
  final paths = (await db.clearChatMessages(bare)).paths;
  await mediaStore.deletePaths(paths);
}

class XmppNotifySection extends ConsumerWidget {
  const XmppNotifySection({super.key, required this.chatJid});
  final String chatJid;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ref.watch(chatProvider(chatJid)).value;
    if (chat == null) return const SizedBox.shrink();
    return ChatNotifySection(
      mode: chatNotifyModeOf(
        muted: chat.muted,
        alwaysNotify: chat.alwaysNotify,
      ),
      onTap: (anchor) => pickChatNotifyMode(
        anchor,
        db: resolveChatKey(chatJid).session.db,
        chat: chat,
        chatKey: chatJid,
      ),
    );
  }
}

/// Exports the local transcript as a plain-text file after an explicit
/// unencrypted-copy warning (Telegram / monocles readable export).
Future<void> exportChatHistory(BuildContext context, String chatJid) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final confirmed = await showAdaptiveForm<bool>(
    size: FormSize.confirmation,
    context: context,
    builder: (ctx) => AdaptiveDialog(
      title: Text(l10n.exportChatWarningTitle),
      content: Text(l10n.exportChatWarningBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l10n.exportChat),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  try {
    final resolved = resolveChatKey(chatJid);
    final chat = await resolved.session.db.getChat(resolved.jid);
    final messages = await resolved.session
        .timeline(resolved.jid)
        .watch()
        .first;
    final title = chat?.title.trim().isNotEmpty == true
        ? chat!.title.trim()
        : resolved.jid;
    final text = formatChatExport(
      title: title,
      peer: resolved.jid,
      messages: messages,
    );
    final safe = resolved.jid.replaceAll(RegExp(r'[^A-Za-z0-9._@-]'), '_');
    final stamp = formatExportStamp(DateTime.now())
        .replaceAll(RegExp(r'[^0-9]'), '')
        .substring(0, 12);
    final uri = await FilePicker.saveFile(
      fileName: 'resonchat_${safe}_$stamp.txt',
      bytes: Uint8List.fromList(utf8.encode(text)),
      mimeType: 'text/plain',
    );
    if (uri == null) return;
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.exportChatSaved(uri.toString()))),
    );
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.exportChatFailed('$e'))),
    );
  }
}
