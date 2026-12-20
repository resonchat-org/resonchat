// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// List rows for the Contacts tab (idle roster, search hits, section chrome).

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/roster/last_seen.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/ui/accounts/account_color.dart';
import 'package:resonchat/ui/accounts/account_list_chrome.dart';
import 'package:resonchat/ui/avatar/contact_avatar.dart';
import 'package:resonchat/ui/contacts/contacts_viewmodel.dart';
import 'package:resonchat/ui/contacts/groups_bookmarks_page.dart';
import 'package:resonchat/ui/dialog_cell.dart';
import 'package:resonchat/ui/expressive.dart';
import 'package:resonchat/ui/home/open_chat.dart';
import 'package:resonchat/ui/room/create_group_sheet.dart';
import 'package:resonchat/ui/room/join_room_sheet.dart';
import 'package:resonchat/ui/room/matrix/directory_page.dart';
import 'package:resonchat/ui/room/xmpp/channel_discovery_sheet.dart';
import 'package:resonchat/ui/room/xmpp/create_channel_sheet.dart';
import 'package:resonchat/ui/spaces/matrix/spaces_page.dart';
import 'package:resonchat/ui/theme.dart';

TextStyle _detailStyle(Color color) {
  return TextStyle(
    color: color,
    fontSize: AppDimens.timeFontSize,
    height: 1.15,
  );
}

/// Second line of a contact row. [leading] sits on the left (last seen).
/// When it is absent, [rest] starts at the left of the line.
Widget? _secondLine({
  String? leading,
  required Color leadingColor,
  required List<Widget> rest,
}) {
  if (leading == null && rest.isEmpty) return null;
  final children = <Widget>[
    if (leading != null)
      Flexible(
        child: Text(
          leading,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _detailStyle(leadingColor),
        ),
      ),
    for (final part in rest) Flexible(child: part),
  ];
  return Row(
    children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        children[i],
      ],
    ],
  );
}

class IdleContactsList extends StatelessWidget {
  const IdleContactsList({
    super.key,
    required this.contacts,
    required this.bookmarkCount,
    required this.onAddContact,
    this.filterAccountId,
  });

  final List<AccountContact> contacts;
  final int bookmarkCount;
  final VoidCallback onAddContact;

  /// When set, Groups opens with this account pre-selected.
  final String? filterAccountId;

  List<Widget> _prefix(BuildContext context) {
    final l10n = context.l10n;
    final accountId = filterAccountId;
    final sessions = accountHub.sessions.where(
      (s) => accountId == null || s.account.id == accountId,
    );
    return [
      ContactActionTile(
        icon: Icons.person_add_outlined,
        title: l10n.addContact,
        onTap: onAddContact,
      ),
      if (sessions.isNotEmpty)
        ContactActionTile(
          icon: Icons.login,
          title: l10n.joinGroup,
          onTap: () => showJoinRoomSheet(context, accountId: accountId),
        ),
      if (sessions.isNotEmpty)
        ContactActionTile(
          icon: Icons.group_add_outlined,
          title: sessions.every((s) => s.account.protocol == ProtocolId.matrix)
              ? l10n.matrixCreateGroup
              : l10n.createPrivateGroup,
          onTap: () async {
            final room = await showCreatePrivateGroupSheet(
              context,
              accountId: accountId,
            );
            if (context.mounted && room != null) openChat(context, room.key);
          },
        ),
      for (final session in sessions.whereType<MatrixSession>()) ...[
        ContactActionTile(
          icon: Icons.travel_explore_outlined,
          title: sessions.length == 1
              ? l10n.publicRooms
              : '${l10n.publicRooms} · ${session.account.label}',
          onTap: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => MatrixDirectory(session)),
          ),
        ),

        ContactActionTile(
          icon: Icons.hub_outlined,
          title: sessions.length == 1
              ? l10n.matrixSpaces
              : '${l10n.matrixSpaces} · ${session.account.label}',
          onTap: () => showMatrixSpaces(context, session),
        ),
      ],
      if (sessions.whereType<XmppSession>().isNotEmpty) ...[
        ContactActionTile(
          icon: Icons.travel_explore_outlined,
          title: l10n.discoverChannels,
          onTap: () => showChannelDiscoverySheet(context, accountId: accountId),
        ),
        ContactActionTile(
          icon: Icons.campaign_outlined,
          title: l10n.createPublicChannel,
          onTap: () =>
              showCreatePublicChannelSheet(context, accountId: accountId),
        ),
      ],
      GroupsBookmarkEntry(
        count: bookmarkCount,
        filterAccountId: filterAccountId,
      ),
      SearchSectionHeader(title: l10n.contacts),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final rows = <Widget>[
      ..._prefix(context),
      if (contacts.isEmpty && bookmarkCount == 0)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: Text(
              l10n.noContactsYet,
              style: TextStyle(color: tg.textSecondary),
            ),
          ),
        )
      else
        ...contacts.map(
          (entry) => ContactRosterTile(
            entry: entry,
            showAccountColor: filterAccountId == null,
          ),
        ),
    ];
    final children = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row is SearchSectionHeader) {
        children.add(ExpressiveSectionLabel(row.title));
        continue;
      }
      children.add(
        ExpressiveEntrance(
          index: i.clamp(0, 6),
          child: ExpressiveCard(
            margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            padding: EdgeInsets.zero,
            radius: 22,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: row,
            ),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(top: 6, bottom: 96),
      children: children,
    );
  }
}

/// One shortcut row, drawn like a contact: round icon, then the title.
class ContactActionTile extends StatelessWidget {
  const ContactActionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    return DialogCell(
      onTap: onTap,
      leading: _actionAvatar(icon, tg.accent),
      title: title,
    );
  }
}

Widget _actionAvatar(IconData icon, Color accent) {
  return CircleAvatar(
    radius: AppDimens.avatarChats / 2,
    backgroundColor: accent.withValues(alpha: 0.18),
    child: Icon(icon, color: accent),
  );
}

class SearchSectionHeader extends StatelessWidget {
  const SearchSectionHeader({super.key, required this.title, this.count});

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final count = this.count;
    final label = count == null ? title : '$title · $count';
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.chatsHorizontalPadding,
        12,
        AppDimens.chatsHorizontalPadding,
        4,
      ),
      child: Text(label, style: context.appText.sectionHeader),
    );
  }
}

class SearchExpandToggle extends StatelessWidget {
  const SearchExpandToggle({
    super.key,
    required this.expanded,
    required this.hiddenCount,
    required this.onTap,
  });

  final bool expanded;
  final int hiddenCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final label = expanded
        ? l10n.searchShowLess
        : l10n.searchShowMore(hiddenCount);
    return ListTile(
      dense: true,
      title: Text(label, style: TextStyle(color: tg.accent, fontSize: 14)),
      trailing: Icon(
        expanded ? Icons.expand_less : Icons.expand_more,
        color: tg.accent,
      ),
      onTap: onTap,
    );
  }
}

class ContactRosterTile extends ConsumerWidget {
  const ContactRosterTile({
    super.key,
    required this.entry,
    this.showAccountColor = true,
  });

  final AccountContact entry;

  /// Account halo and via label. Off when the list is filtered to one account.
  final bool showAccountColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tg = context.appColors;
    final multi =
        showAccountColor && ref.watch(accountHubProvider).accounts.length > 1;
    final accent = accountAccent(entry.account.userId);
    final showPresence = entry.account.protocol == ProtocolId.xmpp;
    final presence = showPresence
        ? ref.watch(contactPresenceProvider(entry.ref.key)).value
        : null;
    final seen = lastSeenLine(context.l10n, presence?.idleSince);
    final chat = ref.watch(chatProvider(entry.ref.key)).value;
    final title = conversationDisplayName(
      storedLocalNickname: chat?.localNickname,
      title: entry.name,
      jid: entry.userId,
      isRoom: false,
    );
    final jid = title == entry.userId ? null : entry.userId;
    return DialogCell(
      onTap: () async {
        final key = await ref
            .read(contactsViewModelProvider.notifier)
            .openContact(entry);
        if (!context.mounted || key == null) return;
        openChat(context, key);
      },
      leading: accountAvatarRing(
        show: multi,
        accent: accent,
        child: ContactAvatar(
          jid: entry.userId,
          chatKey: entry.ref.key,
          title: title,
          showPresence: showPresence,
          presence: presence?.show,
        ),
      ),
      title: title,
      subtitle: _secondLine(
        leading: seen,
        leadingColor: tg.textSecondary,
        rest: [
          if (multi) accountViaText(entry.account.userId, accent),
          if (jid != null)
            Text(
              jid,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _detailStyle(tg.textSecondary),
            ),
        ],
      ),
    );
  }
}

class AddJidTile extends StatelessWidget {
  const AddJidTile({super.key, required this.jid, required this.onTap});

  final String jid;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    return DialogCell(
      onTap: onTap,
      leading: _actionAvatar(Icons.person_add, tg.accent),
      title: l10n.addContact,
      subtitle: Text(
        jid,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _detailStyle(tg.textSecondary),
      ),
      trailing: Icon(Icons.arrow_forward, color: tg.accent, size: 20),
    );
  }
}

class AddGroupTile extends StatelessWidget {
  const AddGroupTile({super.key, required this.jid, required this.onTap});

  final String jid;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    return DialogCell(
      onTap: onTap,
      leading: _actionAvatar(Icons.group_add_outlined, tg.accent),
      title: l10n.joinGroup,
      subtitle: Text(
        jid,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _detailStyle(tg.textSecondary),
      ),
      trailing: Icon(Icons.arrow_forward, color: tg.accent, size: 20),
    );
  }
}

class GroupsBookmarkEntry extends StatelessWidget {
  const GroupsBookmarkEntry({
    super.key,
    required this.count,
    this.filterAccountId,
  });

  final int count;
  final String? filterAccountId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    return DialogCell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              GroupsBookmarksPage(initialAccountId: filterAccountId),
        ),
      ),
      leading: _actionAvatar(Icons.groups, tg.accent),
      title: l10n.groups,
      subtitle: Text(
        count == 0 ? l10n.groupBookmarksEmpty : l10n.groupBookmarksCount(count),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _detailStyle(tg.textSecondary),
      ),
      trailing: Icon(Icons.chevron_right, color: tg.textSecondary),
    );
  }
}
