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

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/roster/entity_time.dart';
import 'package:resonchat/protocols/xmpp/roster/vcard.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/contacts/last_seen.dart';
import 'package:resonchat/ui_features/contacts/xmpp/subscription.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/profile/auto_translate_sheet.dart';
import 'package:resonchat/ui_features/profile/chat_profile_sections.dart';
import 'package:resonchat/ui_features/profile/xmpp/chat_profile_sections.dart';

final contactVCardProvider = FutureProvider.autoDispose.family<VCard?, String>((
  ref,
  chatJid,
) async {
  final resolved = resolveChatKey(chatJid);
  return resolved.session.xmpp.fetchVCard(JID.fromString(resolved.jid));
});

final contactStatusMessageProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, chatJid) async {
      final resolved = resolveChatKey(chatJid);
      final xmpp = resolved.session.xmpp;
      return xmpp.fetchVCardNote(JID.fromString(resolved.jid));
    });

class XmppContactProfilePage extends ConsumerWidget {
  const XmppContactProfilePage({super.key, required this.chatJid});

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
    final vcard = ref.watch(contactVCardProvider(chatJid)).value;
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
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(title: Text(shown)),
      body: ExpressiveBackdrop(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            ExpressiveEntrance(
              child: ExpressiveCard(
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                radius: 28,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tg.accent.withValues(alpha: 0.12),
                      ),
                      child: CircleAvatar(
                        radius: 44,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .primaryContainer,
                        child: Text(
                          firstInitial(shown, peer),
                          style: TextStyle(
                            fontSize: 34,
                            color: Theme.of(context)
                                .colorScheme
                                .onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      heading,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (statusMessage != null && statusMessage.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          statusMessage,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            peer,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.copyJid,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => unawaited(_copyJid(context, peer)),
                          icon: Icon(
                            Icons.copy_outlined,
                            size: 18,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            ExpressiveEntrance(
              index: 1,
              child: ExpressiveGroup(
                dividers: true,
                children: [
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

                  ListTile(
                    leading: const Icon(Icons.public),
                    title: Text(l10n.contactTime),
                    trailing: const Icon(Icons.refresh),
                    onTap: !connected
                        ? null
                        : () async {
                            Duration? offset;
                            try {
                              offset = await xmpp.contactOffset(peer);
                            } catch (_) {
                              offset = null;
                            }
                            if (!context.mounted) return;
                            final message = offset == null
                                ? l10n.timeUnavailable
                                : '${DateTime.now().toUtc().add(offset).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC${formatOffset(offset)}';
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(content: Text(message)));
                          },
                  ),
                  ChatProfileSectionTitle(l10n.relationship),
                  ListTile(
                    leading: Icon(
                      contact?.isMutual ?? false
                          ? Icons.how_to_reg
                          : Icons.person_add,
                      color: tg.unreadBadge,
                    ),
                    title: Text(
                      contact?.summary(l10n) ?? l10n.subscriptionUnknown,
                    ),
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
                ],
              ),
            ),

            if (vcard != null) _VCardDetails(card: vcard),
            ChatEncryptionSection(chatJid: chatJid),
            XmppNotifySection(chatJid: chatJid),
            ChatRecentThreadsSection(chatJid: chatJid),
            ChatAutoTranslateSection(chatKey: chatJid),
            ChatAppearanceSection(chatJid: chatJid),

            if (chat?.isGroup != true)
              CallButton.profile(ChatRef.tryParse(chatJid)!),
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
                      await toggleBlocked(chatJid, currentlyBlocked: blocked);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            blocked
                                ? l10n.contactUnblocked
                                : l10n.contactBlocked,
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
      ),
    );
  }
}

Future<void> _copyJid(BuildContext context, String jid) async {
  await Clipboard.setData(ClipboardData(text: jid));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
}

/// Conversations contact-details "Delete from roster". The transcript stays.
Future<void> confirmDeleteContact(
  BuildContext context,
  String chatJid,
  String peer,
) async {
  final l10n = context.l10n;
  final confirmed = await showConfirmationDialog(
    context,
    title: l10n.deleteContact,
    body: l10n.deleteContactConfirm(peer),
    actionLabel: l10n.deleteContact,
    destructive: true,
  );
  if (!confirmed || !context.mounted) return;
  final xmpp = resolveChatKey(chatJid).session.xmpp;
  final ok = await xmpp.removeContact(peer);
  if (!context.mounted) return;
  if (!ok) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.contactDeleteFailed)));
    return;
  }
  Navigator.of(context).pop();
}

class _VCardDetails extends StatelessWidget {
  const _VCardDetails({required this.card});

  final VCard card;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final rows = <({IconData icon, String value})>[];
    final org = [
      if (card.organisation != null) card.organisation!,
      if (card.jobTitle != null) card.jobTitle!,
      if (card.role != null) card.role!,
    ].join(' · ');
    if (org.trim().isNotEmpty) {
      rows.add((icon: Icons.business_outlined, value: org));
    }
    if (card.email != null) {
      rows.add((icon: Icons.alternate_email, value: card.email!));
    }
    if (card.phone != null) {
      rows.add((icon: Icons.phone_outlined, value: card.phone!));
    }
    if (card.url != null) {
      rows.add((icon: Icons.link, value: card.url!));
    }
    final address = card.address?.oneLine;
    if (address != null && address.isNotEmpty) {
      rows.add((icon: Icons.place_outlined, value: address));
    }
    if (card.birthday != null) {
      rows.add((icon: Icons.cake_outlined, value: card.birthday!));
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChatProfileSectionTitle(l10n.contactDetails),
        for (final row in rows)
          ListTile(
            leading: Icon(row.icon, color: tg.textSecondary),
            title: Text(row.value),
            trailing: Icon(
              Icons.copy_outlined,
              size: 16,
              color: tg.textSecondary,
            ),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: row.value));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(l10n.copied)));
            },
          ),
      ],
    );
  }
}
