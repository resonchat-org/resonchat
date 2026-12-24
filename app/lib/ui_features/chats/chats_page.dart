// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chat list translated from Telegram for Android's `DialogsActivity`
// (GPL-2.0-or-later): avatar, two-line text column, unread badge,
// pinned affordance. Top pill searches messages (not add-contact).

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/persistence/recent_searches.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_features/chats/chat_row.dart';
import 'package:resonchat/ui_features/chats/chats_filter_bar.dart';
import 'package:resonchat/ui_features/chats/search.dart';
import 'package:resonchat/ui_features/contacts/contact_actions.dart';
import 'package:resonchat/ui_features/home/workspace_list.dart';

class ChatsPage extends ConsumerStatefulWidget {
  const ChatsPage({super.key, this.activeChatKey, this.onSelect});

  final ValueChanged<OpenChatArgs>? onSelect;
  final String? activeChatKey;

  @override
  ConsumerState<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends ConsumerState<ChatsPage> {
  final _query = TextEditingController();
  String _needle = '';
  Timer? _debounce;

  /// Display-only: Messages vs Unread. Receiving is unchanged.
  ChatsListScope _scope = ChatsListScope.messages;

  /// Display-only: null = every account.
  String? _accountId;

  /// Rows already painted. A sliver disposes rows outside the cache extent, so
  /// their entrance widget must know whether this is a genuinely new chat or
  /// the same chat scrolling back into view; only the former animates.
  final Set<String> _seenRowKeys = <String>{};
  bool _rowsSeeded = false;

  /// Nagram/Telegram dialog action mode. Empty = normal list.
  final Set<String> _selectedKeys = <String>{};

  /// Anchor for Shift-click range selection in the chat list.
  String? _selectionAnchorKey;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
  }

  bool _onHardwareKey(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _selectedKeys.isNotEmpty) {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
        _clearSelection();
        return true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 280), () {
      if (mounted) setState(() => _needle = value.trim());
    });
  }

  void _toggleSelection(AccountChat entry) {
    final key = entry.ref.key;
    if (key.isEmpty) return;
    final anchor = _selectionAnchorKey;
    if (HardwareKeyboard.instance.isShiftPressed &&
        anchor != null &&
        anchor != key &&
        _selectedKeys.contains(anchor)) {
      final list = _applyFilters(
        ref.read(chatsProvider).asData?.value ?? const <AccountChat>[],
      );
      final fromIndex = list.indexWhere((e) => e.ref.key == anchor);
      final toIndex = list.indexWhere((e) => e.ref.key == key);
      if (fromIndex >= 0 && toIndex >= 0) {
        final from = fromIndex < toIndex ? fromIndex : toIndex;
        final to = fromIndex < toIndex ? toIndex : fromIndex;
        setState(() {
          for (var i = from; i <= to; i++) {
            final candidate = list[i].ref.key;
            if (candidate.isNotEmpty) _selectedKeys.add(candidate);
          }
        });
        return;
      }
    }
    setState(() {
      if (_selectedKeys.remove(key)) {
        if (_selectionAnchorKey == key) _selectionAnchorKey = null;
      } else {
        _selectedKeys.add(key);
        _selectionAnchorKey = key;
      }
    });
  }

  void _startSelection(AccountChat entry) {
    if (entry.ref.key.isEmpty) return;
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      if (_selectedKeys.isEmpty) {
        _debounce?.cancel();
        _query.clear();
        _needle = '';
      }
      _selectedKeys.add(entry.ref.key);
      _selectionAnchorKey = entry.ref.key;
    });
  }

  void _clearSelection() {
    if (_selectedKeys.isEmpty) return;
    setState(() {
      _selectedKeys.clear();
      _selectionAnchorKey = null;
    });
  }

  List<AccountChat> _selectedEntries() {
    final list = ref.read(chatsProvider).asData?.value ?? const <AccountChat>[];
    return [
      for (final entry in list)
        if (_selectedKeys.contains(entry.ref.key)) entry,
    ];
  }

  Future<void> _bulkRestore() async {
    await _runBulk((service, entry) => service.restore(entry.chat.id));
  }

  /// Telegram Desktop selection right-click menu: every bulk action available
  /// on the selected chats plus Clear selection.
  Future<void> _showSelectionContextMenu(Offset globalPosition) async {
    final entries = _selectedEntries();
    if (entries.isEmpty) return;
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final allPinned = entries.every((entry) => entry.chat.pinned);
    final allMuted = entries.every(
      (entry) => entry.chat.notifyMode == ChatNotifyMode.never,
    );
    final anyUnread = entries.any((entry) => entry.chat.hasUnread);
    final allArchived = entries.every((entry) => entry.chat.archived);
    final actions = <({IconData icon, String label, VoidCallback run})>[
      (
        icon: allPinned ? Icons.push_pin_outlined : Icons.push_pin,
        label: allPinned ? l10n.unpin : l10n.pin,
        run: () => unawaited(
          _runBulk((service, entry) => service.pin(entry.chat.id, !allPinned)),
        ),
      ),
      (
        icon: allMuted ? Icons.notifications_none : Icons.notifications_off,
        label: allMuted ? l10n.unmute : l10n.mute,
        run: () => unawaited(
          _runBulk(
            (service, entry) => service.setNotifyMode(
              entry.chat.id,
              allMuted ? ChatNotifyMode.all : ChatNotifyMode.never,
            ),
          ),
        ),
      ),
      (
        icon: anyUnread
            ? Icons.mark_chat_read_outlined
            : Icons.mark_chat_unread_outlined,
        label: anyUnread ? l10n.markRead : l10n.markUnread,
        run: () => unawaited(
          _runBulk(
            (service, entry) => service.setUnread(entry.chat.id, !anyUnread),
          ),
        ),
      ),
      (
        icon: allArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
        label: allArchived ? l10n.unarchive : l10n.archive,
        run: () => unawaited(allArchived ? _bulkRestore() : _bulkArchive()),
      ),
    ];
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final point = overlay.globalToLocal(globalPosition);
    final clearIndex = actions.length;
    final picked = await showMenu<int>(
      context: context,
      position: RelativeRect.fromSize(point & Size.zero, overlay.size),
      items: [
        for (final (index, action) in actions.indexed)
          PopupMenuItem(
            value: index,
            height: 40,
            child: Row(
              children: [
                Icon(action.icon, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Flexible(child: Text(action.label)),
              ],
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: clearIndex,
          height: 40,
          child: Row(
            children: [
              Icon(Icons.deselect, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Flexible(child: Text(l10n.clearSelection)),
            ],
          ),
        ),
      ],
    );
    if (!mounted || picked == null) return;
    if (picked == clearIndex) {
      _clearSelection();
    } else {
      actions[picked].run();
    }
  }

  Future<void> _runBulk(
    Future<void> Function(ConversationService service, AccountChat entry)
    action,
  ) async {
    final rows = _selectedEntries();
    if (rows.isEmpty) {
      _clearSelection();
      return;
    }
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final hub = ref.read(accountHubProvider);
    var failed = 0;
    for (final entry in rows) {
      final service = hub.session(entry.account.id)?.conversations;
      if (service == null) {
        failed++;
        continue;
      }
      try {
        await action(service, entry);
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    if (failed > 0) {
      messenger.showSnackBar(SnackBar(content: Text(l.operationFailed)));
    }
    _clearSelection();
  }

  Future<void> _bulkArchive() async {
    final rows = _selectedEntries();
    if (rows.isEmpty) {
      _clearSelection();
      return;
    }
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final hub = ref.read(accountHubProvider);
    final archived = <AccountChat>[];
    for (final entry in rows) {
      final service = hub.session(entry.account.id)?.conversations;
      if (service == null) continue;
      try {
        await service.archive(entry.chat.id);
        archived.add(entry);
      } catch (_) {}
    }
    if (!mounted) return;
    _clearSelection();
    if (archived.length < rows.length) {
      messenger.showSnackBar(SnackBar(content: Text(l.operationFailed)));
    }
    if (archived.isEmpty) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(l.chatsArchived(archived.length)),
        action: SnackBarAction(
          label: l.undo,
          onPressed: () {
            for (final entry in archived) {
              final service = hub.session(entry.account.id)?.conversations;
              if (service != null) unawaited(service.restore(entry.chat.id));
            }
          },
        ),
      ),
    );
  }

  void _openHit(SearchHit hit) {
    unawaited(appPrefs.rememberQuery(_needle));
    openChat(
      context,
      hit.chatKey,
      onSelect: widget.onSelect,
      focusMessageAnchor: hit.messageAnchor,
    );
  }

  @override
  Widget build(BuildContext context) {
    final chats = ref.watch(chatsProvider);
    final l10n = context.l10n;
    final desktop = AppLayout.of(context) == AppLayout.desktop;
    void openSearch() =>
        AppNavigator.of(context)
            .openSearch(accountId: _accountId, initial: _query.text);
    final results = desktop
        ? null
        : historyResults(
            ref,
            needle: _needle,
            account: _accountId,
            onOpen: _openHit,
          );

    final hub = ref.watch(accountHubProvider);
    final knownChats = chats.asData?.value ?? const <AccountChat>[];
    final selectedEntries = [
      for (final entry in knownChats)
        if (_selectedKeys.contains(entry.ref.key)) entry,
    ];
    final selecting = _selectedKeys.isNotEmpty;
    final allPinned =
        selectedEntries.isNotEmpty &&
        selectedEntries.every((entry) => entry.chat.pinned);
    final anyUnread = selectedEntries.any((entry) => entry.chat.hasUnread);
    final allMuted =
        selectedEntries.isNotEmpty &&
        selectedEntries.every(
          (entry) => entry.chat.notifyMode == ChatNotifyMode.never,
        );
    final allArchived =
        selectedEntries.isNotEmpty &&
        selectedEntries.every((entry) => entry.chat.archived);
    // If the filtered account was disabled, drop the filter so we do not
    // show an empty list while other enabled accounts still have chats —
    // and so we never keep pinning the UI to a session that no longer exists.
    final filterId = _accountId;
    if (filterId != null &&
        !hub.accounts.any((a) => a.id == filterId && a.enabled)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _accountId == filterId) {
          setState(() => _accountId = null);
        }
      });
    }

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectedKeys.isNotEmpty) _clearSelection();
      },
      child: WorkspaceList(
        title: l10n.tabChats,
        selectionCount: selecting ? _selectedKeys.length : 0,
        onClearSelection: _clearSelection,
        selectionActions: [
          if (selecting) ...[
            IconButton(
              tooltip: allPinned ? l10n.unpin : l10n.pin,
              icon: Icon(allPinned ? Icons.push_pin_outlined : Icons.push_pin),
              onPressed: () => unawaited(
                _runBulk(
                  (service, entry) => service.pin(entry.chat.id, !allPinned),
                ),
              ),
            ),
            IconButton(
              tooltip: allMuted ? l10n.unmute : l10n.mute,
              icon: Icon(
                allMuted ? Icons.notifications_none : Icons.notifications_off,
              ),
              onPressed: () => unawaited(
                _runBulk(
                  (service, entry) => service.setNotifyMode(
                    entry.chat.id,
                    allMuted ? ChatNotifyMode.all : ChatNotifyMode.never,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: anyUnread ? l10n.markRead : l10n.markUnread,
              icon: Icon(
                anyUnread
                    ? Icons.mark_chat_read_outlined
                    : Icons.mark_chat_unread_outlined,
              ),
              onPressed: () => unawaited(
                _runBulk(
                  (service, entry) =>
                      service.setUnread(entry.chat.id, !anyUnread),
                ),
              ),
            ),
            IconButton(
              tooltip: allArchived ? l10n.unarchive : l10n.archive,
              icon: Icon(
                allArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
              ),
              onPressed: () =>
                  unawaited(allArchived ? _bulkRestore() : _bulkArchive()),
            ),
          ],
        ],
        actions: [
          if (!desktop)
            IconButton(
              icon: const Icon(Icons.edit_square),
              tooltip: l10n.newChat,
              onPressed: () => unawaited(
                showNewChatSheet(context, ref, accountId: _accountId),
              ),
            ),
          if (!desktop)
            IconButton(
              icon: const Icon(Icons.tune),
              tooltip: l10n.searchFilters,
              onPressed: openSearch,
            ),
        ],
        onOpenSearch: desktop ? openSearch : null,
        accounts: hub.accounts,
        accountId: _accountId,
        onAccountChanged: (id) => setState(() => _accountId = id),
        query: _query,
        hint: l10n.searchMessages,
        onChanged: _onQueryChanged,
        onClear: () {
          _debounce?.cancel();
          _query.clear();
          setState(() => _needle = '');
        },
        child: results != null
            ? _filteredScroll(body: results)
            : chats.when(
                data: (list) {
                  final filtered = _applyFilters(list);
                  final enteringRows = _rowEntrances(filtered);
                  final emptyLabel = list.isEmpty
                      ? l10n.noConversationsYet
                      : (_scope == ChatsListScope.unread
                            ? l10n.noUnreadConversations
                            : l10n.noConversationsYet);
                  return SlidableAutoCloseBehavior(
                    child: CustomScrollView(
                      slivers: [
                        if (!selecting) SliverToBoxAdapter(child: _filterBar()),
                        if (filtered.isEmpty)
                          SliverToBoxAdapter(
                            child: EmptyWorkspaceList(emptyLabel),
                          )
                        else
                          SliverPadding(
                            padding: const EdgeInsets.only(top: 6, bottom: 96),
                            sliver: SliverList.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, i) {
                                final entry = filtered[i];
                                final key = entry.ref.key;
                                return _ChatRowEntrance(
                                  key: ValueKey('row-entrance-$key'),
                                  animate: enteringRows.contains(key),
                                  child: ChatRow(
                                    key: ValueKey(key),
                                    entry: entry,
                                    showAccountChrome: _accountId == null,
                                    selectionMode: selecting,
                                    selected: selecting
                                        ? _selectedKeys.contains(key)
                                        : widget.activeChatKey == key,
                                    onLongPress: () => _startSelection(entry),
                                    onToggleSelected: () =>
                                        _toggleSelection(entry),
                                    onSelect: () => _startSelection(entry),
                                    onSelectionMenu: (position) => unawaited(
                                      _showSelectionContextMenu(position),
                                    ),
                                    onOpen: () => openChat(
                                      context,
                                      key,
                                      onSelect: widget.onSelect,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '$e',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _filterBar() => ChatsFilterBar(
    scope: _scope,
    onScopeChanged: (s) => setState(() => _scope = s),
  );

  /// Filter header + nested scrollable body (search results).
  Widget _filteredScroll({required Widget body}) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _filterBar()),
        SliverFillRemaining(hasScrollBody: true, child: body),
      ],
    );
  }

  List<AccountChat> _applyFilters(List<AccountChat> list) {
    Iterable<AccountChat> rows = list;
    final accountId = _accountId;
    if (accountId != null) {
      rows = rows.where((c) => c.account.id == accountId);
    }
    if (_scope == ChatsListScope.unread) {
      rows = rows.where((c) => c.chat.hasUnread);
    }
    return rows.toList(growable: false);
  }

  /// Keys that should play the row entrance on this frame.
  Set<String> _rowEntrances(List<AccountChat> rows) {
    if (!_rowsSeeded) {
      if (rows.isEmpty) return const <String>{};
      _rowsSeeded = true;
      final initial = {for (final row in rows) row.ref.key};
      _seenRowKeys.addAll(initial);
      return initial;
    }
    final fresh = <String>{
      for (final row in rows)
        if (!_seenRowKeys.contains(row.ref.key)) row.ref.key,
    };
    _seenRowKeys.addAll(fresh);
    return fresh;
  }
}

/// One row sliding in the first time it is painted. Later rebuilds and rows
/// scrolling back into view are static; [animate] is decided by the page.
class _ChatRowEntrance extends StatefulWidget {
  const _ChatRowEntrance({
    super.key,
    required this.animate,
    required this.child,
  });

  final bool animate;
  final Widget child;

  @override
  State<_ChatRowEntrance> createState() => _ChatRowEntranceState();
}

class _ChatRowEntranceState extends State<_ChatRowEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: kMotionBase,
    value: 1,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.animate ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return;
    }
    _controller.value = 0;
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = kMotionStandard.transform(_controller.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 6 * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}
