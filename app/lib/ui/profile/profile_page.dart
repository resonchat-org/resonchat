// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Contact profile page.
//
// Reached from the chat AppBar ⋮. Answers who this account is, subscription,
// appearance, and fingerprint / verification details.
//
// Everything here is read from real state. A page that shows plausible
// values is worse than one that shows nothing.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/roster/last_seen.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/chat/auto_translate_sheet.dart';
import 'package:resonchat/ui/chat/chat_profile_sections.dart';
import 'package:resonchat/ui/theme.dart';

final contactStatusMessageProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, chatJid) async {
      final resolved = resolveChatKey(chatJid);
      final xmpp = resolved.session.xmpp;
      return xmpp.fetchVCardNote(JID.fromString(resolved.jid));
    });

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key, required this.chatJid});

  /// [ChatRef.key].
  final String chatJid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final resolved = resolveChatKey(chatJid);
    final peer = resolved.jid;
    final xmpp = resolved.session.xmpp;
    final chat = ref.watch(chatProvider(chatJid)).value;
    final contact = ref.watch(contactStateProvider(chatJid)).value;
    final presence = ref.watch(contactPresenceProvider(chatJid)).value;
    final connected = xmpp.state == ConnectionStatus.connected;
    final seen = lastSeenLine(l10n, presence?.idleSince);
    final liveStatus = presence?.status?.trim();
    final statusMessage = (liveStatus != null && liveStatus.isNotEmpty)
        ? liveStatus
        : ref.watch(contactStatusMessageProvider(chatJid)).value;

    final shown = conversationDisplayName(
      storedLocalNickname: chat?.localNickname,
      title: chat?.title ?? '',
      jid: peer,
      isRoom: false,
    );
    final heading = displayNameHeading(
      shown,
      conversationDisplayName(
        storedLocalNickname: null,
        title: chat?.title ?? '',
        jid: peer,
        isRoom: false,
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(shown)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 44,
                  backgroundColor: tg.accent.withValues(alpha: 0.18),
                  child: Text(
                    firstInitial(shown, peer),
                    style: TextStyle(
                      fontSize: 34,
                      color: tg.accent,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(heading, style: const TextStyle(fontSize: 20)),
                if (statusMessage != null && statusMessage.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      statusMessage,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: tg.textSecondary),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        peer,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: tg.textSecondary),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.copyJid,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(_copyJid(context, peer)),
                      icon: Icon(
                        Icons.copy_outlined,
                        size: 18,
                        color: tg.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          ConversationDisplayNameTile(
            chatKey: chatJid,
            jid: peer,
            isRoom: false,
          ),

          ListTile(
            leading: const Icon(Icons.circle_outlined),
            title: Text(presenceLabel(l10n, presence?.show)),
            subtitle: seen == null
                ? null
                : Text(seen, style: context.appText.caption),
          ),

          ChatProfileSectionTitle(l10n.relationship),
          ListTile(
            leading: Icon(
              contact?.isMutual ?? false ? Icons.how_to_reg : Icons.person_add,
              color: tg.unreadBadge,
            ),
            title: Text(contact?.summary ?? l10n.subscriptionUnknown),
            subtitle: Text(
              contact?.isMutual ?? false
                  ? l10n.subscriptionMutualSummary
                  : l10n.subscriptionNotMutualSummary,
              style: context.appText.caption,
            ),
            trailing: (contact?.isMutual ?? true) || !connected
                ? null
                : TextButton(
                    onPressed: () =>
                        xmpp.requestSubscription(JID.fromString(peer)),
                    child: Text(l10n.askAgain),
                  ),
          ),

          ChatEncryptionSection(chatJid: chatJid),
          ChatNotifySection(chatJid: chatJid),
          ChatRecentThreadsSection(chatJid: chatJid),
          ChatAutoTranslateSection(chatJid: chatJid),
          ChatAppearanceSection(chatJid: chatJid),

          ChatProfileSectionTitle(l10n.actions),
          if (chat?.isGroup != true) ...[
            Builder(
              builder: (context) {
                final blocked = ref.watch(isBlockedProvider(chatJid));
                return ListTile(
                  leading: Icon(
                    blocked ? Icons.lock_open : Icons.block,
                    color: blocked ? null : tg.danger,
                  ),
                  title: Text(
                    blocked
                        ? l10n.unblockContact(peer)
                        : l10n.blockContact(peer),
                    style: blocked ? null : TextStyle(color: tg.danger),
                  ),
                  subtitle: Text(
                    blocked
                        ? l10n.unblockContactSubtitle
                        : l10n.blockContactSubtitle,
                  ),
                  onTap: () async {
                    await toggleBlocked(
                      ref,
                      chatJid,
                      currentlyBlocked: blocked,
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          blocked ? l10n.contactUnblocked : l10n.contactBlocked,
                        ),
                      ),
                    );
                  },
                );
              },
            ),
            if (contact?.inRoster == true)
              ListTile(
                leading: Icon(Icons.person_remove, color: tg.danger),
                title: Text(
                  l10n.deleteContact,
                  style: TextStyle(color: tg.danger),
                ),
                subtitle: Text(l10n.deleteContactSummary),
                onTap: connected
                    ? () => confirmDeleteContact(context, chatJid, peer)
                    : () => ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(l10n.notConnectedTryAgain)),
                      ),
              ),
          ],
          ChatHistoryActions(chatJid: chatJid),
        ],
      ),
    );
  }
}

Future<void> _copyJid(BuildContext context, String jid) async {
  await Clipboard.setData(ClipboardData(text: jid));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(context.l10n.jidCopied)));
}

/// Conversations contact-details "Delete from roster". The transcript stays.
Future<void> confirmDeleteContact(
  BuildContext context,
  String chatJid,
  String peer,
) async {
  final l10n = context.l10n;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.deleteContact),
      content: Text(l10n.deleteContactConfirm(peer)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l10n.deleteContact),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final xmpp = resolveChatKey(chatJid).session.xmpp;
  final ok = await xmpp.removeContact(peer);
  if (!context.mounted) return;
  if (!ok) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.couldNotDeleteContact)));
    return;
  }
  Navigator.of(context).pop();
}
