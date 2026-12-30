// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/contacts/contacts_viewmodel.dart';
import 'package:resonchat/ui_features/contacts/last_seen.dart';
import 'package:resonchat/ui_features/contacts/manual_join_indicator.dart';
import 'package:resonchat/ui_features/home/workspace_placeholder.dart';
import 'package:resonchat/ui_features/profile/conversation_profile.dart';

Future<void> openRosterContact(
  BuildContext context,
  WidgetRef ref,
  AccountContact contact,
) async {
  final key = await ref
      .read(contactsViewModelProvider.notifier)
      .openContact(contact);
  if (context.mounted && key != null) openChat(context, key);
}

Future<void> openBookmark(BuildContext context, AccountBookmark row) async {
  await row.open();
  if (context.mounted) openChat(context, row.ref.key);
}

typedef ContactSelection = ({String key, bool group});

/// Only rows in this workspace preview on a single click. Mobile pages and
/// separate pickers continue to open the conversation directly.
class ContactPreview extends InheritedWidget {
  const ContactPreview({
    super.key,
    required this.selection,
    required this.select,
    required super.child,
  });
  final ContactSelection? selection;
  final ValueChanged<ContactSelection> select;
  static ContactPreview? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ContactPreview>();
  @override
  bool updateShouldNotify(ContactPreview oldWidget) =>
      oldWidget.selection != selection;
}

class DesktopContacts extends ConsumerStatefulWidget {
  const DesktopContacts({
    super.key,
    required this.contacts,
    required this.groups,
    required this.list,
  });
  final List<AccountContact> contacts;
  final List<AccountBookmark> groups;
  final Widget list;

  @override
  ConsumerState<DesktopContacts> createState() => _DesktopContactsState();
}

class _DesktopContactsState extends ConsumerState<DesktopContacts> {
  ContactSelection? _selection;

  @override
  Widget build(BuildContext context) {
    final selected = _selection;
    final contact = selected?.group == false
        ? widget.contacts.where((c) => c.ref.key == selected!.key).firstOrNull
        : null;
    final group = selected?.group == true
        ? widget.groups.where((g) => g.ref.key == selected!.key).firstOrNull
        : null;
    final l = context.l10n;
    Widget? detail;
    if (group != null || contact != null) {
      final account = group?.account ?? contact!.account;
      final id = group?.roomId ?? contact!.userId;
      final key = selected!.key;
      final chat = ref.watch(chatProvider(key)).value;
      final title = conversationDisplayName(
        storedLocalNickname: chat?.localNickname,
        title: group?.displayName ?? contact!.name,
        jid: id,
        isRoom: group != null,
      );
      final session = ref.watch(accountSessionProvider(account.id));
      final presence = contact == null
          ? null
          : ref.watch(contactPresenceProvider(key)).value;
      final summary = switch (session) {
        MatrixSession() when group != null => session.room(id)?.topic,
        XmppSession() when group != null =>
          session.xmpp.membership
              .localChat(id, nick: chat?.mucNick ?? '')
              ?.subject,
        _ => presence?.status,
      }?.trim();
      final theme = Theme.of(context);
      final address = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SelectableText(
              id,
              textAlign: TextAlign.center,
              style: title == id ? theme.textTheme.titleLarge : null,
            ),
          ),
          IconButton(
            tooltip: l.copyJid,
            icon: const Icon(Icons.copy_outlined, size: 18),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: id));
              if (context.mounted) {
                AppNotice.of(context).info(l.copied);
              }
            },
          ),
        ],
      );
      detail = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ChatAvatar(
                group?.ref ?? contact!.ref,
                isGroup: group != null,
                title: title,
                radius: 42,
              ),
              const SizedBox(height: 18),
              if (title == id)
                address
              else
                SelectableText(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
              if (presence != null)
                Text(
                  contactStatus(l, presence),
                  style: theme.textTheme.bodySmall,
                ),
              if (summary != null && summary.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
              const SizedBox(height: 12),
              if (title != id) address,
              if (group?.autoJoin == false) const ManualJoinIndicator(),
              ContactOwnerAccount(account: account),
              const SizedBox(height: 24),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => group != null
                        ? openBookmark(context, group)
                        : openRosterContact(context, ref, contact!),
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: Text(l.sendMessage),
                  ),
                  if (session is XmppSession || session is MatrixSession)
                    OutlinedButton(
                      onPressed: () => openConversationProfile(
                        context,
                        chatJid: key,
                        group: group != null,
                        embedded: true,
                      ),
                      child: Text(l.details),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return TwoColumnLayout(
      resizable: true,
      list: ContactPreview(
        selection: selected,
        select: (value) => setState(() => _selection = value),
        child: widget.list,
      ),
      detail: detail == null
          ? const WorkspacePlaceholder.contacts()
          : Material(child: detail),
    );
  }
}

class ContactOwnerAccount extends ConsumerWidget {
  const ContactOwnerAccount({super.key, required this.account});
  final Account account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visible = ref.watch(
      accountMarkersProvider.select((markers) => markers.length > 1),
    );
    if (!visible) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurfaceVariant;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppDimens.controlRadius),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.contactOwnerAccount,
            style: theme.textTheme.labelMedium?.copyWith(color: secondary),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              AccountDot(account.id),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(account.label, style: theme.textTheme.titleSmall),
                    if (account.label != account.userId)
                      SelectableText(
                        account.userId,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: secondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
