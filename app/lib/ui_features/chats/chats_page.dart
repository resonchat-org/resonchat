// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chat list translated from Telegram for Android's `DialogsActivity`
// (GPL-2.0-or-later): avatar, two-line text column, unread badge,
// pinned affordance. Top pill searches messages (not add-contact).

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/conversation.dart';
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

  @override
  void dispose() {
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

  Future<void> _openHit(SearchHit hit) async {
    unawaited(appPrefs.rememberQuery(_needle));
    final key = hit.chatKey;
    openChat(
      context,
      key,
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
    final searching = !desktop && _needle.isNotEmpty;
    final results = searching
        ? ref.watch(
            historySearchProvider((
              needle: _needle,
              key: null,
              account: _accountId,
              filter: noFilter,
            )),
          )
        : null;

    final hub = ref.watch(accountHubProvider);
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

    return WorkspaceList(
      title: l10n.tabChats,
      actions: [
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
      child: searching
          ? results!.when(
              data: (messages) {
                final titles = _chatTitles(ref);
                final hits = [
                  for (final m in messages) SearchHit.fromMatch(m, titles),
                ];
                return _filteredScroll(
                  body: SearchResults(
                    hits: hits,
                    running: false,
                    onOpen: _openHit,
                  ),
                );
              },
              loading: () => _filteredScroll(
                body: SearchResults(
                  hits: const [],
                  running: true,
                  onOpen: (_) {},
                ),
              ),
              error: (e, _) => _filteredScroll(
                body: Center(
                  child: Text(
                    l10n.searchFailed('$e'),
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ),
            )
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
                      SliverToBoxAdapter(child: _filterBar()),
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
                                  selected: widget.activeChatKey == key,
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

  Map<String, String> _chatTitles(WidgetRef ref) {
    final list = ref.read(chatsProvider).asData?.value ?? const [];
    return {for (final c in list) c.ref.key: c.chat.conversationName};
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
