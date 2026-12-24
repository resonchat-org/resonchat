// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// List rows for the Contacts tab (idle roster, search hits, section chrome).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/contacts/desktop_contacts.dart';
import 'package:resonchat/ui_features/contacts/groups_bookmarks_page.dart';
import 'package:resonchat/ui_features/contacts/last_seen.dart';
import 'package:resonchat/ui_features/dialog_cell.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/home/workspace_list.dart';
import 'package:resonchat/ui_features/room/create_group_sheet.dart';
import 'package:resonchat/ui_features/room/join_room_sheet.dart';
import 'package:resonchat/ui_features/room/matrix/directory_page.dart';
import 'package:resonchat/ui_features/room/xmpp/channel_discovery_page.dart';
import 'package:resonchat/ui_features/room/xmpp/create_channel_sheet.dart';
import 'package:resonchat/ui_features/spaces/matrix/spaces_page.dart';

TextStyle? _detailStyle(BuildContext context, Color color) {
  return Theme.of(context).textTheme.labelSmall
      ?.copyWith(color: color, height: 1.15);
}

/// Second line of a contact row. [leading] sits on the left (last seen).
/// When it is absent, [rest] starts at the left of the line.
Widget? _secondLine(
  BuildContext context, {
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
          style: _detailStyle(context, leadingColor),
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
    this.inlineGroups,
    required this.onAddContact,
    this.filterAccountId,
    this.showActionTiles = true,
  });

  final List<AccountContact> contacts;
  final int bookmarkCount;
  final List<AccountBookmark>? inlineGroups;
  final VoidCallback onAddContact;

  /// When set, Groups opens with this account pre-selected.
  final String? filterAccountId;

  /// Desktop shows creation shortcuts inline; phones open them from the
  /// compose button so the roster stays visible without scrolling.
  final bool showActionTiles;

  List<Widget> _prefix(BuildContext context) {
    final l10n = context.l10n;
    final accountId = filterAccountId;
    final sessions = accountHub.sessions.where(
      (s) => accountId == null || s.account.id == accountId,
    );
    return [
      if (showActionTiles) ...[
        ContactActionTile(
          icon: Icons.person_add_outlined,
          title: l10n.addContact,
          onTap: onAddContact,
        ),
        if (sessions.isNotEmpty)
          ContactActionTile(
            icon: Icons.login,
            title: l10n.joinRoom,
            onTap: () => showJoinRoomSheet(context, accountId: accountId),
          ),
        if (sessions.isNotEmpty)
          ContactActionTile(
            icon: Icons.group_add_outlined,
            title:
                sessions.every((s) => s.account.protocol == ProtocolId.matrix)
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
                ? l10n.publicDirectory
                : '${l10n.publicDirectory} · ${session.account.label}',
            onTap: () => showMatrixDirectory(context, session),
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
            onTap: () =>
                showChannelDiscoveryPage(context, accountId: accountId),
          ),
          ContactActionTile(
            icon: Icons.campaign_outlined,
            title: l10n.createPublicChannel,
            onTap: () =>
                showCreatePublicChannelSheet(context, accountId: accountId),
          ),
        ],
      ],
      GroupsBookmarkEntry(
        count: bookmarkCount,
        filterAccountId: filterAccountId,
        inlineGroups: inlineGroups,
      ),
      SearchSectionHeader(title: l10n.contacts),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final rows = <Widget>[
      ..._prefix(context),
      if (contacts.isEmpty && bookmarkCount == 0)
        EmptyWorkspaceList(l10n.noContactsYet, icon: Icons.people_outline)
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
      if (inlineGroups != null || row is EmptyWorkspaceList) {
        children.add(row);
        continue;
      }
      children.add(ExpressiveEntrance(index: i.clamp(0, 6), child: row));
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
    return DialogCell(onTap: onTap, leading: _actionAvatar(icon), title: title);
  }
}

Widget _actionAvatar(IconData icon) {
  return ExpressiveIconBadge(icon: icon, size: 44, iconSize: 22);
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
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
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
    final scheme = Theme.of(context).colorScheme;
    final label = expanded
        ? l10n.searchShowLess
        : l10n.searchShowMore(hiddenCount);
    return ListTile(
      dense: true,
      title: Text(
        label,
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(color: scheme.primary),
      ),
      trailing: Icon(
        expanded ? Icons.expand_less : Icons.expand_more,
        color: scheme.primary,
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
    final scheme = Theme.of(context).colorScheme;
    final multi =
        showAccountColor && ref.watch(accountHubProvider).accounts.length > 1;
    final accent = accountAccent(entry.account.userId);
    final presence = ref.watch(contactPresenceProvider(entry.ref.key)).value;
    final seen = lastSeenLine(context.l10n, presence?.idleSince);
    final chat = ref.watch(chatProvider(entry.ref.key)).value;
    final title = conversationDisplayName(
      storedLocalNickname: chat?.localNickname,
      title: entry.name,
      jid: entry.userId,
      isRoom: false,
    );
    final jid = title == entry.userId ? null : entry.userId;
    final preview = ContactPreview.maybeOf(context);
    final selection = (key: entry.ref.key, group: false);
    void open() => openRosterContact(context, ref, entry);
    return DialogCell(
      selected: preview?.selection == selection,
      roundedSelection: true,
      onTap: preview == null ? open : () => preview.select(selection),
      onDoubleTap: preview == null ? null : open,
      leading: accountAvatarRing(
        show: multi,
        accent: accent,
        child: ContactAvatar(
          jid: entry.userId,
          chatKey: entry.ref.key,
          title: title,
          showPresence: true,
          presence: presence?.show,
        ),
      ),
      title: title,
      subtitle: _secondLine(
        context,
        leading: seen,
        leadingColor: scheme.onSurfaceVariant,
        rest: [
          if (multi) accountViaText(context, entry.account.userId, accent),
          if (jid != null)
            Text(
              jid,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _detailStyle(context, scheme.onSurfaceVariant),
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
    final scheme = Theme.of(context).colorScheme;
    return DialogCell(
      onTap: onTap,
      leading: _actionAvatar(Icons.person_add),
      title: l10n.addContact,
      subtitle: Text(
        jid,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _detailStyle(context, scheme.onSurfaceVariant),
      ),
      trailing: Icon(Icons.arrow_forward, color: scheme.primary, size: 20),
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
    final scheme = Theme.of(context).colorScheme;
    return DialogCell(
      onTap: onTap,
      leading: _actionAvatar(Icons.group_add_outlined),
      title: l10n.joinRoom,
      subtitle: Text(
        jid,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _detailStyle(context, scheme.onSurfaceVariant),
      ),
      trailing: Icon(Icons.arrow_forward, color: scheme.primary, size: 20),
    );
  }
}

class GroupsBookmarkEntry extends StatefulWidget {
  const GroupsBookmarkEntry({
    super.key,
    required this.count,
    this.filterAccountId,
    this.inlineGroups,
  });

  final int count;
  final String? filterAccountId;
  final List<AccountBookmark>? inlineGroups;

  @override
  State<GroupsBookmarkEntry> createState() => _GroupsBookmarkEntryState();
}

class _GroupsBookmarkEntryState extends State<GroupsBookmarkEntry> {
  final _controller = ExpansibleController();

  @override
  void initState() {
    super.initState();
    final count = widget.inlineGroups?.length ?? 0;
    if (count > 0 && count <= 4) _controller.expand();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _openGroups() => AppNavigator.of(context).openTaskForResult<void>(
    DesktopTask.groups,
    (_) => GroupsBookmarksPage(initialAccountId: widget.filterAccountId),
  );

  @override
  Widget build(BuildContext context) {
    final groups = widget.inlineGroups;
    if (groups == null) return _header();
    return Expansible(
      key: const PageStorageKey('contact-groups'),
      controller: _controller,
      maintainState: false,
      headerBuilder: (_, animation) => Semantics(
        expanded: _controller.isExpanded,
        child: _header(animation),
      ),
      bodyBuilder: (_, _) => Column(
        children: [
          for (final group in groups)
            GroupBookmarkTile(
              row: group,
              showAccountColor: widget.filterAccountId == null,
            ),
        ],
      ),
    );
  }

  Widget _header([Animation<double>? animation]) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final count = widget.inlineGroups?.length ?? widget.count;
    return DialogCell(
      onTap: animation == null ? _openGroups : _controller.toggle,
      roundedSelection: true,
      selected:
          animation != null &&
          _controller.isExpanded &&
          ContactPreview.maybeOf(context)?.selection == null,
      leading: _actionAvatar(Icons.groups),
      title: l10n.groupsAndChannels,
      subtitle: Text(
        count == 0 ? l10n.roomBookmarksEmpty : l10n.roomBookmarksCount(count),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _detailStyle(context, scheme.onSurfaceVariant),
      ),
      trailing: animation == null
          ? Icon(Icons.chevron_right, color: scheme.onSurfaceVariant)
          : RotationTransition(
              turns: animation.drive(Tween(begin: 0.0, end: 0.5)),
              child: Icon(Icons.expand_more, color: scheme.onSurfaceVariant),
            ),
    );
  }
}
