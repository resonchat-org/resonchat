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
import 'package:moxxmpp/moxxmpp.dart' show JID, formatOffset;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/blog/blog_store.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/roster/vcard.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/blog_providers.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/contacts/last_seen.dart';
import 'package:resonchat/ui_features/contacts/xmpp/contact_note_tile.dart';
import 'package:resonchat/ui_features/contacts/xmpp/subscription.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/profile/auto_translate_sheet.dart';
import 'package:resonchat/ui_features/profile/chat_profile_sections.dart';
import 'package:resonchat/ui_features/profile/profile_scaffold.dart';
import 'package:resonchat/ui_features/profile/xmpp/chat_profile_sections.dart';

final contactVCardProvider = FutureProvider.autoDispose.family<VCard?, String>((
  ref,
  chatJid,
) async {
  ref.watch(accountSessionProvider(ChatRef.tryParse(chatJid)!.accountId));
  final resolved = resolveChatKey(chatJid);
  return resolved.session.xmpp.fetchVCard(JID.fromString(resolved.jid));
});

class XmppContactProfilePage extends ConsumerWidget {
  const XmppContactProfilePage({super.key, required this.chatJid});

  /// [ChatRef.key].
  final String chatJid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final resolved = resolveChatKey(chatJid);
    final peer = resolved.jid;
    final xmpp = resolved.session.xmpp;
    final chat = ref.watch(chatProvider(chatJid)).value;
    final contact = ref.watch(contactStateProvider(chatJid)).value;
    final presence = ref.watch(contactPresenceProvider(chatJid)).value;
    final accountId = resolved.session.account.id;
    final connected = ref.watch(
      accountHubProvider.select(
        (hub) => hub.session(accountId)?.status == ConnectionStatus.connected,
      ),
    );
    final seen = lastSeenLine(l10n, presence?.idleSince);
    final blocked = ref.watch(isBlockedProvider(chatJid));
    final vcard = blocked || !connected
        ? null
        : ref.watch(contactVCardProvider(chatJid)).value;
    final groups = sanitiseVCardLine(contact?.groups, maxLength: 400);
    final resources = !connected || blocked
        ? <String>[]
        : xmpp.presence
              .resources(peer)
              .map((full) => sanitiseVCardLine(full.substring(peer.length + 1)))
              .whereType<String>()
              .toList();
    final liveStatus = presence?.status?.trim();
    final statusMessage = (liveStatus != null && liveStatus.isNotEmpty)
        ? liveStatus
        : vcard?.status;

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

    final desktop = DesktopWindows.isTaskRoot(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ProfileScaffold(
      title: shown,
      sections: [
        PageSection.list(l10n.details, Icons.person_outline, [
          ExpressiveEntrance(
            child: ExpressiveCard(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
              child: Column(
                children: [
                  if (blocked)
                    InitialAvatar(title: shown, address: peer, radius: 48)
                  else
                    ContactAvatar(
                      accountId: accountId,
                      jid: peer,
                      title: shown,
                      radius: 48,
                    ),
                  const SizedBox(height: 8),
                  Text(
                    heading,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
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
                        color: scheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        statusMessage,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSecondaryContainer,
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
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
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
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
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
              children: [
                ConversationDisplayNameTile(
                  chatKey: chatJid,
                  jid: peer,
                  isRoom: false,
                ),

                ContactNoteTile(
                  connected ? xmpp.annotations : null,
                  peer,
                  db: resolved.session.db,
                ),
                if (groups != null)
                  ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(l10n.contactGroups),
                    subtitle: SelectableText(groups),
                  ),
                if (resources.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.devices_outlined),
                    title: Text(l10n.contactResources),
                    subtitle: SelectableText(resources.join('\n')),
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
                if (contact != null) ...[
                  ChatProfileSectionTitle(l10n.relationship),
                  ListTile(
                    leading: Icon(
                      contact.isMutual ? Icons.how_to_reg : Icons.person_add,
                      color: scheme.primary,
                    ),
                    title: Text(contact.summary(l10n)),
                    subtitle: Text(
                      contact.isMutual
                          ? l10n.subscriptionMutualSummary
                          : l10n.subscriptionNotMutualSummary,
                      style: context.appText.caption,
                    ),
                    trailing:
                        !contact.canRequestPresence || blocked || !connected
                        ? null
                        : TextButton(
                            onPressed: () async {
                              try {
                                if (await xmpp.requestSubscription(
                                  JID.fromString(peer),
                                )) {
                                  return;
                                }
                              } catch (_) {
                                // The account may have disconnected while sending.
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(l10n.operationFailed)),
                                );
                              }
                            },
                            child: Text(l10n.askAgain),
                          ),
                  ),
                  if (contact.inRoster && !blocked)
                    _FollowBlogTile(
                      session: resolved.session,
                      jid: peer,
                      connected: connected,
                    ),
                ],
              ],
            ),
          ),

          if (vcard != null) ContactVCardDetails(card: vcard),
        ]),
        PageSection.list(l10n.messages, Icons.chat_bubble_outline, [
          ChatEncryptionSection(chatJid: chatJid),
          XmppNotifySection(chatJid: chatJid),
          ChatRecentThreadsSection(chatJid: chatJid),
          ChatAutoTranslateSection(chatKey: chatJid),
          ChatAppearanceSection(chatJid: chatJid),
        ]),
        PageSection.list(l10n.actions, Icons.more_horiz, [
          if (chat?.isGroup != true)
            CallButton.profile(ChatRef.tryParse(chatJid)!),
          if (!desktop) ChatProfileSectionTitle(l10n.actions),
          if (chat?.isGroup != true) ...[
            Builder(
              builder: (context) {
                return ListTile(
                  leading: Icon(
                    blocked ? Icons.lock_open : Icons.block,
                    color: blocked ? null : scheme.error,
                  ),
                  title: Text(
                    blocked
                        ? l10n.unblockContact(peer)
                        : l10n.blockContact(peer),
                    style: blocked ? null : TextStyle(color: scheme.error),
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
                leading: Icon(Icons.person_remove, color: scheme.error),
                title: Text(
                  l10n.deleteContact,
                  style: TextStyle(color: scheme.error),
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
        ]),
      ],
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
  DesktopWindows.finish(context);
}

class ContactVCardDetails extends StatelessWidget {
  const ContactVCardDetails({super.key, required this.card});

  final VCard card;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    void add(IconData icon, String? value, [String? label, String? copyText]) {
      if (value == null || value.isEmpty) return;
      rows.add(
        ListTile(
          leading: Icon(icon, color: scheme.onSurfaceVariant),
          title: Text(value),
          subtitle: label == null
              ? null
              : Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
          trailing: Icon(
            Icons.copy_outlined,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: copyText ?? value));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(l10n.copied)));
          },
        ),
      );
    }

    final full = card.formattedName ?? card.structuredName?.formatted;
    add(Icons.person_outline, full, l10n.contactFullName);
    if (card.nickname != full) {
      add(Icons.badge_outlined, card.nickname, l10n.contactNickname);
    }
    if (card.note != card.status) {
      add(Icons.info_outline, card.note, l10n.contactBiography);
    }
    add(Icons.schedule, card.timeZone, l10n.contactZone);
    final work = [
      card.organisation,
      card.jobTitle,
      card.role,
    ].nonNulls.toSet().toList();
    if (work.isNotEmpty) {
      add(
        Icons.business_outlined,
        work.first,
        work.length > 1 ? work.skip(1).join('\n') : null,
        work.join('\n'),
      );
    }
    add(Icons.alternate_email, card.email);
    add(Icons.phone_outlined, card.phone);
    add(Icons.link, card.url);
    add(Icons.place_outlined, card.address?.oneLine);
    add(Icons.cake_outlined, card.birthday);
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [ChatProfileSectionTitle(l10n.contactDetails), ...rows],
    );
  }
}

class _FollowBlogTile extends ConsumerStatefulWidget {
  const _FollowBlogTile({
    required this.session,
    required this.jid,
    required this.connected,
  });

  final XmppSession session;
  final String jid;
  final bool connected;

  @override
  ConsumerState<_FollowBlogTile> createState() => _FollowBlogTileState();
}

class _FollowBlogTileState extends ConsumerState<_FollowBlogTile> {
  bool _busy = false;

  Future<void> _toggle(bool follow) async {
    if (_busy) return;
    final l10n = context.l10n;
    setState(() => _busy = true);
    final ok = await widget.session.blog.setFollowing(widget.jid, follow);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            follow
                ? l10n.errorSubscribingToFeed
                : l10n.errorUnsubscribingFromFeed,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final accountId = widget.session.account.id;
    final follows =
        ref.watch(blogFollowingProvider(accountId)).value ?? const <String>{};
    final key = normalizeBlogJid(widget.jid);
    final value = key != null && follows.contains(key);
    return SwitchListTile(
      secondary: _busy
          ? const SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.rss_feed_outlined),
      title: Text(l10n.followBlog),
      subtitle: Text(l10n.blogFollowSummary),
      value: value,
      onChanged: widget.connected && !_busy
          ? (next) => unawaited(_toggle(next))
          : null,
    );
  }
}
