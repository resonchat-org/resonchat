// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Contacts tab shell: search field + idle roster or grouped search results.
// Matching, tiles, and side effects live in sibling files.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/matrix_link.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';
import 'package:resonchat/ui_features/contacts/contacts_match.dart';
import 'package:resonchat/ui_features/contacts/contacts_tiles.dart';
import 'package:resonchat/ui_features/contacts/contacts_viewmodel.dart';
import 'package:resonchat/ui_features/contacts/desktop_contacts.dart';
import 'package:resonchat/ui_features/contacts/groups_bookmarks_page.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/home/shell_actions.dart';
import 'package:resonchat/ui_features/qr/qr_scan_page.dart';
import 'package:resonchat/ui_features/qr/qr_scan_result.dart';
import 'package:resonchat/ui_features/room/join_room_sheet.dart';

class ContactsPage extends ConsumerStatefulWidget {
  const ContactsPage({super.key});

  @override
  ConsumerState<ContactsPage> createState() => _ContactsPageState();
}

class _ContactsPageState extends ConsumerState<ContactsPage>
    with SingleTickerProviderStateMixin {
  static const _previewLimit = 3;

  final _query = TextEditingController();
  String _needle = '';
  bool _contactsExpanded = false;
  bool _groupsExpanded = false;

  /// Display-only: null = every account (same as ChatsPage).
  String? _accountId;

  late final AnimationController _accountPanel;
  late final Animation<Offset> _accountSlide;

  @override
  void initState() {
    super.initState();
    _accountPanel = AnimationController(vsync: this, duration: kMotionSlow);
    _accountSlide = Tween<Offset>(
      begin: const Offset(-1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _accountPanel, curve: kMotionSlowCurve));
  }

  @override
  void dispose() {
    _accountPanel.dispose();
    _query.dispose();
    super.dispose();
  }

  void _openAccountPanel() => unawaited(_accountPanel.forward());

  void _closeAccountPanel() => unawaited(_accountPanel.reverse());

  void _onQueryChanged(String value) {
    setState(() {
      _needle = value;
      _contactsExpanded = false;
      _groupsExpanded = false;
    });
  }

  void _clearQuery() {
    _query.clear();
    setState(() {
      _needle = '';
      _contactsExpanded = false;
      _groupsExpanded = false;
    });
  }

  Future<void> _promptAddContact({String? matrixId}) async {
    final submit = await showModalBottomSheet<_AddContactSubmit>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _AddContactSheet(initialAccountId: _accountId, matrixId: matrixId),
    );
    if (submit == null || submit.jid.isEmpty || !mounted) return;
    await _addContact(submit.jid, accountId: submit.accountId);
  }

  Future<void> _scanQr() async {
    final raw = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const QrScanPage()));
    if (raw == null || raw.isEmpty || !mounted) return;
    final link = parseMatrixLink(raw);
    if (link != null && (link.event != null || link.via.isNotEmpty)) {
      return openMatrixLink(context, link);
    }
    final address = matrixScanAddress(raw);
    if (address != null &&
        accountsReadyForActions(protocol: ProtocolId.matrix).isNotEmpty) {
      if (isMatrixRoomAddress(address)) {
        await showJoinRoomSheet(
          context,
          initialRoomJid: address,
          accountId: _accountId,
        );
      } else {
        await _promptAddContact(matrixId: address);
      }
      return;
    }
    await handleQrScanResult(context, raw, accountId: _accountId);
  }

  Future<void> _addContact(String raw, {String? accountId}) async {
    final effectiveAccount =
        accountId ?? defaultActionAccountId(preferred: _accountId);
    final OpenChatResult result;
    try {
      result = await ref
          .read(contactsViewModelProvider.notifier)
          .addContactByJid(raw, accountId: effectiveAccount);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.contactAddFailed)));
      }
      return;
    }
    if (!mounted) return;
    final l10n = context.l10n;
    if (result.invalidAddress) {
      final matrix =
          effectiveAccount != null &&
          accountHub.session(effectiveAccount)?.account.protocol ==
              ProtocolId.matrix;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(matrix ? l10n.matrixInvalidAddress : l10n.invalidJid),
        ),
      );
      return;
    }
    // Conversations: a channel address is joined, never rostered as a contact.
    if (result.isRoom) {
      _clearQuery();
      final room = result.roomId;
      if (result.chatKey != null) {
        openChat(context, result.chatKey!);
        return;
      }
      if (room != null) {
        await showJoinRoomSheet(
          context,
          initialRoomJid: room,
          accountId: effectiveAccount,
        );
      }
      return;
    }
    if (result.chatKey == null) {
      if (effectiveAccount == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.noAccountReady)));
      }
      return;
    }
    _clearQuery();
    final added = result.contactAdded;
    if (added != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added ? l10n.contactRequestSent : l10n.contactAddFailed,
          ),
        ),
      );
    }
    openChat(context, result.chatKey!);
  }

  List<AccountContact> _filterContacts(List<AccountContact> list) {
    final id = _accountId;
    if (id == null) return list;
    return list.where((c) => c.account.id == id).toList();
  }

  List<AccountBookmark> _filterBookmarks(List<AccountBookmark> list) {
    final id = _accountId;
    if (id == null) return list;
    return list.where((b) => b.account.id == id).toList();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final hub = ref.watch(accountHubProvider);
    final filterId = _accountId;
    if (filterId != null &&
        !hub.accounts.any((a) => a.id == filterId && a.enabled)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _accountId == filterId) {
          setState(() => _accountId = null);
        }
      });
    }

    final roster = ref.watch(rosterProvider);
    final bookmarks = ref.watch(bookmarksProvider);
    final bookmarkList = _filterBookmarks(
      bookmarks.asData?.value ?? const <AccountBookmark>[],
    );
    final bookmarkCount = bookmarkList.length;
    final searching = _needle.trim().isNotEmpty;
    final value = _needle.trim();
    final jid = completeJidCandidate(value);
    final matrixUser = jid == null && MatrixConfig.validUserId(value);
    final matrixRoom = jid == null && isMatrixRoomAddress(value);
    final protocol = jid != null ? ProtocolId.xmpp : ProtocolId.matrix;
    final actionId =
        searching &&
            (filterId == null ||
                hub.session(filterId)?.account.protocol == protocol)
        ? defaultActionAccountId(preferred: filterId, protocol: protocol)
        : null;
    final contact = actionId == null
        ? null
        : jid ?? (matrixUser ? value : null);
    final room = actionId == null ? null : jid ?? (matrixRoom ? value : null);
    void join(String address) => unawaited(
      showJoinRoomSheet(context, initialRoomJid: address, accountId: actionId),
    );
    void add(String address) =>
        unawaited(_addContact(address, accountId: actionId));

    final desktop = AppLayout.of(context) == AppLayout.desktop;
    final listPane = Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !desktop,
        toolbarHeight: desktop ? 48 : null,
        title: Text(l10n.contacts),
        actions: [
          if (hub.sessions.any(
            (s) =>
                s.account.protocol == ProtocolId.xmpp &&
                (filterId == null || filterId == s.account.id),
          ))
            IconButton(
              tooltip: l10n.noteToSelf,
              icon: const Icon(Icons.note_alt_outlined),
              onPressed: () async {
                final accounts = accountsReadyForActions(
                  protocol: ProtocolId.xmpp,
                ).where((a) => filterId == null || filterId == a.id).toList();
                if (accounts.isEmpty) return;
                final picked = accounts.length == 1
                    ? accounts.first.id
                    : await showModalBottomSheet<String>(
                        context: context,
                        builder: (ctx) => ListView(
                          shrinkWrap: true,
                          children: [
                            for (final a in accounts)
                              ListTile(
                                title: Text(a.label),
                                subtitle: Text(a.userId),
                                onTap: () => Navigator.pop(ctx, a.id),
                              ),
                          ],
                        ),
                      );
                if (picked == null || !context.mounted) return;
                final a = hub.session(picked)?.account;
                if (a == null) return;
                final jid = a.userId.split('/').first;
                final db = hub.database(picked);
                await db.upsertChat(jid, isGroup: false);
                if ((await db.getChat(jid))?.localNickname.isEmpty == true) {
                  await db.setLocalNickname(
                    jid,
                    LocalNickname.tryParse(l10n.noteToSelf),
                  );
                }
                if (context.mounted) {
                  openChat(
                    context,
                    ChatRef(accountId: picked, conversationId: jid).key,
                  );
                }
              },
            ),
          if (supportsQrScan)
            IconButton(
              icon: const Icon(Icons.qr_code_scanner),
              tooltip: l10n.scanQrCode,
              onPressed: () => unawaited(_scanQr()),
            ),
          ...compactShellActions(context),
        ],
      ),
      body: ExpressiveBackdrop(
        child: AccountFilterOverlay(
          controller: _accountPanel,
          slide: _accountSlide,
          accounts: hub.accounts,
          selectedAccountId: _accountId,
          onDismiss: _closeAccountPanel,
          onSelected: (id) {
            setState(() => _accountId = id);
            _closeAccountPanel();
          },
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppDimens.chatsHorizontalPadding,
                  8,
                  AppDimens.chatsHorizontalPadding,
                  8,
                ),
                child: Row(
                  children: [
                    AccountFilterMenuButton(onPressed: _openAccountPanel),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _query,
                        onChanged: _onQueryChanged,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) {
                          if (contact != null) {
                            add(contact);
                          } else if (room != null) {
                            join(room);
                          }
                        },
                        style: TextStyle(
                          fontSize: AppDimens.chatSubtitleFontSize,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: l10n.searchContactsHint,
                          hintStyle: TextStyle(color: tg.textSecondary),
                          prefixIcon: Icon(
                            Icons.search,
                            size: 18,
                            color: tg.textSecondary,
                          ),
                          suffixIcon: searching
                              ? IconButton(
                                  icon: Icon(
                                    Icons.clear,
                                    color: tg.textSecondary,
                                    size: 20,
                                  ),
                                  tooltip: l10n.cancel,
                                  onPressed: _clearQuery,
                                )
                              : null,
                          filled: true,
                          fillColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.5),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20),
                            borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.primary,
                              width: 1.4,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: roster.when(
                  data: (list) {
                    final contacts = _filterContacts(list);
                    if (!searching) {
                      return IdleContactsList(
                        contacts: contacts,
                        bookmarkCount: bookmarkCount,
                        inlineGroups: desktop ? bookmarkList : null,
                        filterAccountId: _accountId,
                        onAddContact: () => unawaited(_promptAddContact()),
                      );
                    }
                    return _SearchResults(
                      contacts: contacts,
                      bookmarks: bookmarkList,
                      needle: _needle,
                      contactsExpanded: _contactsExpanded,
                      groupsExpanded: _groupsExpanded,
                      previewLimit: _previewLimit,
                      onToggleContacts: () => setState(
                        () => _contactsExpanded = !_contactsExpanded,
                      ),
                      onToggleGroups: () =>
                          setState(() => _groupsExpanded = !_groupsExpanded),
                      contactAddress: contact,
                      roomAddress: room,
                      onAddJid: add,
                      onAddGroup: join,
                      showAccountColor: _accountId == null,
                    );
                  },
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('$e')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!desktop) return listPane;
    return DesktopContacts(
      contacts: _filterContacts(roster.value ?? const []),
      groups: bookmarkList,
      list: listPane,
    );
  }
}

class _SearchResults extends ConsumerWidget {
  const _SearchResults({
    required this.contacts,
    required this.bookmarks,
    required this.needle,
    required this.contactsExpanded,
    required this.groupsExpanded,
    required this.previewLimit,
    required this.onToggleContacts,
    required this.onToggleGroups,
    required this.contactAddress,
    required this.roomAddress,
    required this.onAddJid,
    required this.onAddGroup,
    required this.showAccountColor,
  });

  final List<AccountContact> contacts;
  final List<AccountBookmark> bookmarks;
  final String needle;
  final bool contactsExpanded;
  final bool groupsExpanded;
  final int previewLimit;
  final VoidCallback onToggleContacts;
  final VoidCallback onToggleGroups;
  final String? contactAddress;
  final String? roomAddress;
  final ValueChanged<String> onAddJid;
  final ValueChanged<String> onAddGroup;
  final bool showAccountColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final chats = ref.watch(chatsProvider).value ?? const <AccountChat>[];

    final contactHits = contacts
        .where(
          (c) => _matchesEither(
            shown: conversationDisplayName(
              storedLocalNickname: _chatOf(
                chats,
                c.account.id,
                c.userId,
              )?.localNickname,
              title: c.name,
              jid: c.userId,
              isRoom: false,
            ),
            also: c.displayName,
            jid: c.userId,
          ),
        )
        .toList();
    final groupHits = bookmarks
        .where(
          (g) => _matchesEither(
            shown: conversationDisplayName(
              storedLocalNickname: _chatOf(
                chats,
                g.account.id,
                g.roomId,
              )?.localNickname,
              title: g.displayName,
              jid: g.roomId,
              isRoom: true,
            ),
            also: g.displayName,
            jid: g.roomId,
          ),
        )
        .toList();

    final contact = contactAddress;
    final room = roomAddress;
    bool same(Account owner, String a, String b) =>
        owner.protocol == ProtocolId.matrix
        ? a == b
        : a.toLowerCase() == b.toLowerCase();
    final showAddContact =
        contact != null &&
        !contacts.any((c) => same(c.account, c.userId, contact));
    final showAddGroup =
        room != null && !bookmarks.any((g) => same(g.account, g.roomId, room));

    if (!showAddContact &&
        !showAddGroup &&
        contactHits.isEmpty &&
        groupHits.isEmpty) {
      return ExpressiveEmptyState(
        icon: Icons.search_off,
        title: l10n.noContactsMatch,
      );
    }

    final rows = <Widget>[
      if (showAddContact)
        AddJidTile(jid: contact, onTap: () => onAddJid(contact)),
      if (showAddGroup) AddGroupTile(jid: room, onTap: () => onAddGroup(room)),
      if (contactHits.isNotEmpty) ...[
        SearchSectionHeader(title: l10n.contacts, count: contactHits.length),
        ...visibleSlice(
          contactHits,
          expanded: contactsExpanded,
          limit: previewLimit,
        ).map(
          (e) =>
              ContactRosterTile(entry: e, showAccountColor: showAccountColor),
        ),
        if (contactHits.length > previewLimit)
          SearchExpandToggle(
            expanded: contactsExpanded,
            hiddenCount: contactHits.length - previewLimit,
            onTap: onToggleContacts,
          ),
      ],
      if (groupHits.isNotEmpty) ...[
        SearchSectionHeader(
          title: l10n.groupsAndChannels,
          count: groupHits.length,
        ),
        ...visibleSlice(
          groupHits,
          expanded: groupsExpanded,
          limit: previewLimit,
        ).map(
          (g) => GroupBookmarkTile(row: g, showAccountColor: showAccountColor),
        ),
        if (groupHits.length > previewLimit)
          SearchExpandToggle(
            expanded: groupsExpanded,
            hiddenCount: groupHits.length - previewLimit,
            onTap: onToggleGroups,
          ),
      ],
    ];

    return ListView.separated(
      itemCount: rows.length,
      separatorBuilder: (context, i) {
        final cur = rows[i];
        if (cur is SearchSectionHeader || cur is SearchExpandToggle) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(left: 82),
          child: Divider(height: 0.5, color: tg.separator),
        );
      },
      itemBuilder: (context, i) => rows[i],
    );
  }

  /// A display name hides the roster or bookmark name from the row, not from
  /// search. Either string is a hit.
  bool _matchesEither({
    required String shown,
    required String also,
    required String jid,
  }) {
    if (matchesNameOrJid(name: shown, jid: jid, needle: needle)) return true;
    if (also == shown) return false;
    return matchesNameOrJid(name: also, jid: jid, needle: needle);
  }
}

Conversation? _chatOf(List<AccountChat> chats, String accountId, String jid) {
  for (final row in chats) {
    if (row.account.id == accountId && row.chat.id == jid) return row.chat;
  }
  return null;
}

class _AddContactSubmit {
  const _AddContactSubmit({required this.jid, required this.accountId});
  final String jid;
  final String? accountId;
}

/// Same shape as the join-room sheet: a short form pulled up from the bottom.
class _AddContactSheet extends StatefulWidget {
  const _AddContactSheet({this.initialAccountId, this.matrixId});
  final String? matrixId;

  final String? initialAccountId;

  @override
  State<_AddContactSheet> createState() => _AddContactSheetState();
}

class _AddContactSheetState extends State<_AddContactSheet> {
  final _jid = TextEditingController();
  late String? _accountId;

  @override
  void initState() {
    super.initState();
    _accountId = defaultActionAccountId(
      preferred: widget.initialAccountId,
      protocol: widget.matrixId == null ? null : ProtocolId.matrix,
    );
    _jid.text = widget.matrixId ?? '';
    _jid.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _jid.dispose();
    super.dispose();
  }

  bool get _matrix =>
      _accountId != null &&
      accountHub.session(_accountId!)?.account.protocol == ProtocolId.matrix;
  String? get _address {
    final value = _jid.text.trim();
    if (!_matrix) return completeJidCandidate(value);
    return MatrixConfig.validUserId(value) || isMatrixRoomAddress(value)
        ? value
        : null;
  }

  void _submit() {
    final jid = _address;
    if (jid == null) return;
    if (_accountId == null && accountsReadyForActions().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.noAccountReady)));
      return;
    }
    Navigator.of(context)
        .pop(_AddContactSubmit(jid: jid, accountId: _accountId));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final jid = _address;
    final typed = _jid.text.trim();
    final jidError = typed.isNotEmpty && jid == null
        ? (_matrix ? l10n.matrixInvalidAddress : l10n.invalidJid)
        : null;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.addContact, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          AccountActionPicker(
            accounts: widget.matrixId == null
                ? null
                : accountsReadyForActions(protocol: ProtocolId.matrix),
            selectedId: _accountId,
            onChanged: (id) => setState(() => _accountId = id),
          ),
          TextField(
            controller: _jid,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (jid != null) _submit();
            },
            decoration: InputDecoration(
              labelText: _matrix ? l10n.matrixAddress : l10n.jid,
              hintText: _matrix ? l10n.matrixAddressHint : l10n.jidHint,
              errorText: jidError,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: jid == null ? null : _submit,
            child: Text(l10n.addContact),
          ),
        ],
      ),
    );
  }
}
