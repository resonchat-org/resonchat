// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Blogs (XEP-0277 microblog) feed across XMPP accounts.

import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/blog.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/widgets/list_cell.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/blog/xmpp/blog_composer_page.dart';
import 'package:resonchat/ui_features/blog/xmpp/blog_post_card.dart';
import 'package:resonchat/ui_features/chats/chats_filter_bar.dart';
import 'package:resonchat/ui_features/home/workspace_list.dart';

class BlogsPage extends ConsumerStatefulWidget {
  const BlogsPage({super.key});

  @override
  ConsumerState<BlogsPage> createState() => _BlogsPageState();
}

class _BlogsPageState extends ConsumerState<BlogsPage> {
  final _query = TextEditingController();
  String _needle = '';
  String? _accountId;
  _PostIdentity? _selection;
  _BlogScope _scope = _BlogScope.posts;
  bool _refreshing = false;
  bool _suggestionsVisible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh(silent: true));
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool silent = false}) async {
    if (_refreshing) return;
    final sessions = ref
        .read(accountHubProvider)
        .sessions
        .whereType<XmppSession>()
        .where(
          (s) =>
              s.status == ConnectionStatus.connected &&
              (_accountId == null || s.account.id == _accountId),
        )
        .toList();
    if (sessions.isEmpty) {
      if (!silent && mounted) {
        AppNotice.of(context).error(context.l10n.notConnectedTryAgain);
      }
      return;
    }
    if (mounted) setState(() => _refreshing = true);
    try {
      for (final session in sessions) {
        await session.blog.refresh();
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _follow(BlogFollowSuggestion suggestion) async {
    final l10n = context.l10n;
    final session = ref.read(accountHubProvider).session(suggestion.account.id);
    if (session is! XmppSession) return;
    if (session.status != ConnectionStatus.connected) {
      AppNotice.of(context).error(l10n.notConnectedTryAgain);
      return;
    }
    final ok = await session.blog.setFollowing(suggestion.jid, true);
    if (!mounted) return;
    if (!ok) {
      AppNotice.of(context).error(l10n.errorSubscribingToFeed);
      return;
    }
    unawaited(_refresh(silent: true));
  }

  Future<void> _compose() async {
    final l10n = context.l10n;
    final ready = accountsReadyForActions(protocol: ProtocolId.xmpp);
    final preferred = _accountId;
    final candidates = ready
        .where((a) => preferred == null || a.id == preferred)
        .toList();
    final accountId =
        candidates.firstOrNull?.id ??
        defaultActionAccountId(preferred: preferred, protocol: ProtocolId.xmpp);
    if (accountId == null) {
      AppNotice.of(context).error(l10n.noAccountReady);
      return;
    }
    final result = await AppNavigator.of(context).openTaskForResult<bool>(
      DesktopTask.blogCompose,
      (_) => BlogComposerPage(accountId: accountId),
    );
    if (mounted && result == true) unawaited(_refresh(silent: true));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hub = ref.watch(accountHubProvider);
    final xmppAccounts = [
      for (final account in hub.accounts)
        if (account.protocol == ProtocolId.xmpp &&
            account.enabled &&
            hub.session(account.id) != null)
          account,
    ];
    final xmppSessions = hub.xmppSessions;
    final filterId = _accountId;
    if (filterId != null && !xmppAccounts.any((a) => a.id == filterId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _accountId == filterId) {
          setState(() => _accountId = null);
        }
      });
    }

    final posts = ref.watch(blogPostsProvider);
    final needle = _needle.trim().toLowerCase();

    final suggestions = <BlogFollowSuggestion>[];
    for (final session in xmppSessions) {
      if (_accountId != null && session.account.id != _accountId) continue;
      suggestions.addAll(
        ref.watch(blogSuggestionsProvider(session.account.id)),
      );
    }

    final desktop = AppLayout.isDesktop;
    final showAccount = _accountId == null && xmppAccounts.length > 1;
    final browsingSuggestions = desktop && _scope == _BlogScope.suggestions;
    if (browsingSuggestions && needle.isNotEmpty) {
      suggestions.removeWhere(
        (s) =>
            !s.displayName.toLowerCase().contains(needle) &&
            !s.jid.toLowerCase().contains(needle),
      );
    }
    final filtered = posts.whenData((entries) {
      final matches = <BlogPostEntry>[];
      for (final entry in entries) {
        if (_accountId != null && entry.account.id != _accountId) continue;
        if (!browsingSuggestions && needle.isNotEmpty) {
          final post = entry.post;
          final haystack = '${post.title}\n${post.content}\n${post.author}'
              .toLowerCase();
          if (!haystack.contains(needle)) continue;
        }
        matches.add(entry);
      }
      return matches;
    });
    final entries = filtered.value ?? const <BlogPostEntry>[];
    final selected = _selection == null
        ? null
        : entries.where((entry) => entry.identity == _selection).firstOrNull;
    void select(BlogPostEntry? entry) =>
        setState(() => _selection = entry?.identity);
    void clearSearch() {
      _query.clear();
      setState(() => _needle = '');
    }

    void searchTag(String tag) {
      final value = tag.startsWith('#') ? tag : '#$tag';
      _query.text = value;
      _query.selection = TextSelection.collapsed(offset: value.length);
      setState(() {
        _scope = _BlogScope.posts;
        _needle = value;
      });
    }

    final compose = xmppAccounts.isEmpty ? null : () => unawaited(_compose());

    final feed = filtered.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => EmptyWorkspaceList('$e', icon: Icons.error_outline),
      data: (entries) {
        if (desktop) {
          return _DesktopFeed(
            entries: entries,
            selected: selected,
            showAccount: showAccount,
            scope: _scope,
            onScopeChanged: (scope) => setState(() => _scope = scope),
            suggestions: suggestions,
            onFollow: (suggestion) => unawaited(_follow(suggestion)),
            onSelect: select,
            emptyLabel: browsingSuggestions
                ? (needle.isEmpty
                      ? l10n.noBlogSuggestions
                      : l10n.noContactsMatch)
                : (needle.isEmpty ? l10n.noPostsYet : l10n.noPostsMatch),
          );
        }
        if (entries.isEmpty) {
          final emptyLabel = needle.isNotEmpty
              ? l10n.noPostsMatch
              : l10n.noPostsYet;
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(top: 24, bottom: 96),
            children: [
              EmptyWorkspaceList(emptyLabel, icon: Icons.rss_feed_outlined),
            ],
          );
        }
        return ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(top: 6, bottom: 96),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];
            return BlogPostCard(
              key: ValueKey(entry.identity),
              entry: entry,
              showAccount: showAccount,
              onTagTap: searchTag,
            );
          },
        );
      },
    );

    final suggestionCard = desktop || suggestions.isEmpty
        ? null
        : ExpressiveCard(
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            color: scheme.surfaceContainerLow,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.followSuggestions,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.toggleSuggestions,
                      onPressed: () => setState(
                        () => _suggestionsVisible = !_suggestionsVisible,
                      ),
                      icon: AnimatedRotation(
                        turns: _suggestionsVisible ? 0.5 : 0,
                        duration: motionDuration(context, kMotionFast),
                        curve: motionCurve(context, kMotionFastCurve),
                        child: const Icon(Icons.keyboard_arrow_down),
                      ),
                    ),
                  ],
                ),
                MotionCollapse(
                  visible: _suggestionsVisible,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final suggestion in suggestions)
                          _FollowSuggestionTile(
                            suggestion: suggestion,
                            onFollow: () => unawaited(_follow(suggestion)),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );

    final list = desktop
        ? feed
        : Column(
            children: [
              ?suggestionCard,
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _refresh,
                  notificationPredicate: (notification) =>
                      notification.depth == 0,
                  child: feed,
                ),
              ),
            ],
          );

    final workspace = WorkspaceList(
      title: l10n.blogs,
      actions: [
        IconButton(
          icon: const Icon(Icons.edit_square),
          tooltip: l10n.newPost,
          onPressed: compose,
        ),
        _refreshing
            ? const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : IconButton(
                tooltip: l10n.refresh,
                onPressed: () => unawaited(_refresh()),
                icon: const Icon(Icons.refresh),
              ),
      ],
      accounts: xmppAccounts,
      accountId: _accountId,
      onAccountChanged: (id) => setState(() {
        _accountId = id;
        _selection = null;
      }),
      query: _query,
      hint: browsingSuggestions ? l10n.searchContactsHint : l10n.searchBlogs,
      onChanged: (value) => setState(() => _needle = value.trim()),
      onClear: clearSearch,
      onSubmitted: desktop && !browsingSuggestions && entries.isNotEmpty
          ? (_) => select(entries.first)
          : null,
      child: list,
    );
    if (!desktop) return workspace;

    void close() => select(null);
    final noPosts =
        filtered.hasValue &&
        entries.isEmpty &&
        (browsingSuggestions || needle.isEmpty);
    return CallbackShortcuts(
      bindings: {
        if (selected != null)
          const SingleActivator(LogicalKeyboardKey.escape): close,
      },
      child: TwoColumnLayout(
        resizable: true,
        list: workspace,
        detail: selected == null
            ? ExpressiveEmptyState(
                icon: noPosts
                    ? Icons.rss_feed_outlined
                    : Icons.article_outlined,
                title: noPosts ? l10n.blogs : l10n.selectBlogPost,
                subtitle: noPosts ? l10n.blogFeedHint : null,
              )
            : Focus(
                autofocus: true,
                skipTraversal: true,
                child: BlogPostCard(
                  key: ValueKey(selected.identity),
                  entry: selected,
                  showAccount: showAccount,
                  onTagTap: searchTag,
                  onClose: close,
                ),
              ),
      ),
    );
  }
}

typedef _PostIdentity = ({String account, String author, String id});

extension on BlogPostEntry {
  _PostIdentity get identity =>
      (account: account.id, author: post.author.toLowerCase(), id: post.id);
}

enum _BlogScope { posts, suggestions }

class _DesktopFeed extends StatelessWidget {
  const _DesktopFeed({
    required this.entries,
    required this.selected,
    required this.suggestions,
    required this.scope,
    required this.onScopeChanged,
    required this.showAccount,
    required this.onFollow,
    required this.onSelect,
    required this.emptyLabel,
  });

  final List<BlogPostEntry> entries;
  final BlogPostEntry? selected;
  final List<BlogFollowSuggestion> suggestions;
  final _BlogScope scope;
  final ValueChanged<_BlogScope> onScopeChanged;
  final bool showAccount;
  final ValueChanged<BlogFollowSuggestion> onFollow;
  final ValueChanged<BlogPostEntry> onSelect;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final following = scope == _BlogScope.suggestions;
    final count = following ? suggestions.length : entries.length;
    return CustomScrollView(
      key: const PageStorageKey('desktop-blog-feed'),
      primary: false,
      slivers: [
        SliverToBoxAdapter(
          child: WorkspaceFilterBar<_BlogScope>(
            scope: scope,
            onScopeChanged: onScopeChanged,
            first: (_BlogScope.posts, l10n.blogPosts),
            second: (_BlogScope.suggestions, l10n.followSuggestions),
          ),
        ),
        if (count == 0)
          SliverToBoxAdapter(
            child: EmptyWorkspaceList(
              emptyLabel,
              icon: following
                  ? Icons.person_add_outlined
                  : Icons.rss_feed_outlined,
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.only(top: 6, bottom: 96),
            sliver: SliverList.builder(
              itemCount: count,
              itemBuilder: (context, index) {
                if (following) return _suggestion(context, suggestions[index]);
                final entry = entries[index];
                return BlogPostPreview(
                  key: ValueKey(entry.identity),
                  entry: entry,
                  showAccount: showAccount,
                  selected: entry == selected,
                  onTap: () => onSelect(entry),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _suggestion(BuildContext context, BlogFollowSuggestion suggestion) {
    final theme = Theme.of(context);
    return ListCell(
      key: ValueKey((suggestion.account.id, suggestion.jid)),
      roundedSelection: true,
      leading: AccountRing(
        accountId: suggestion.account.id,
        show: showAccount,
        child: ContactAvatar(
          accountId: suggestion.account.id,
          jid: suggestion.jid,
          title: suggestion.displayName,
          radius: AppDimens.avatarChats / 2,
        ),
      ),
      title: suggestion.displayName,
      subtitle: suggestion.displayName == suggestion.jid
          ? null
          : Text(
              suggestion.jid,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      trailing: TextButton(
        onPressed: () => onFollow(suggestion),
        child: Text(context.l10n.follow),
      ),
    );
  }
}

class _FollowSuggestionTile extends StatelessWidget {
  const _FollowSuggestionTile({
    required this.suggestion,
    required this.onFollow,
  });

  final BlogFollowSuggestion suggestion;
  final VoidCallback onFollow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: SizedBox(
        width: 96,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ContactAvatar(
              accountId: suggestion.account.id,
              jid: suggestion.jid,
              title: suggestion.displayName,
              radius: 21,
            ),
            const SizedBox(height: 5),
            Text(
              suggestion.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall,
            ),
            const SizedBox(height: 4),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: onFollow,
              child: Text(l10n.follow),
            ),
          ],
        ),
      ),
    );
  }
}
