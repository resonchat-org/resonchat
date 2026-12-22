// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/contacts/contacts_viewmodel.dart';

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
    Widget detail = Center(
      child: Icon(
        Icons.people_outline,
        size: 60,
        semanticLabel: l.contacts,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
    );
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
      detail = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ContactAvatar(jid: id, chatKey: key, title: title, radius: 42),
              const SizedBox(height: 18),
              SelectableText(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (title != id) SelectableText(id, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              Text(
                account.userId,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (group?.autoJoin == true) Text(l.bookmarkAutoJoin),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => group != null
                    ? openBookmark(context, group)
                    : openRosterContact(context, ref, contact!),
                icon: const Icon(Icons.chat_bubble_outline),
                label: Text(l.sendMessage),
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
      detail: Material(child: detail),
    );
  }
}
