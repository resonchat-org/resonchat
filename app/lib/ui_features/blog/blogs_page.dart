// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Blogs (XEP-0277 microblog) feed across XMPP accounts.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/blog_providers.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/blog/blog_composer_page.dart';
import 'package:resonchat/ui_features/blog/blog_post_card.dart';
import 'package:resonchat/ui_features/expressive.dart';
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.notConnectedTryAgain)),
        );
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.notConnectedTryAgain)));
      return;
    }
    final ok = await session.blog.setFollowing(suggestion.jid, true);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.errorSubscribingToFeed)));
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noAccountReady)));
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
    final desktop = AppLayout.of(context) == AppLayout.desktop;
    final hub = ref.watch(accountHubProvider);
    final xmppAccounts = [
      for (final account in hub.accounts)
        if (account.protocol == ProtocolId.xmpp &&
            account.enabled &&
            hub.session(account.id) != null)
          account,
    ];
    final xmppSessions = hub.sessions
        .whereType<XmppSession>()
        .where((s) => s.account.protocol == ProtocolId.xmpp)
        .toList();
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

    final feed = posts.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => EmptyWorkspaceList('$e', icon: Icons.error_outline),
      data: (entries) {
        final filtered = <BlogPostEntry>[];
        for (final entry in entries) {
          if (_accountId != null && entry.account.id != _accountId) continue;
          if (needle.isNotEmpty) {
            final post = entry.post;
            final haystack = '${post.title}\n${post.content}\n${post.author}'
                .toLowerCase();
            if (!haystack.contains(needle)) continue;
          }
          filtered.add(entry);
        }
        if (filtered.isEmpty) {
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
        final showAccount = _accountId == null && xmppAccounts.length > 1;
        return ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(top: 6, bottom: 96),
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final entry = filtered[index];
            final post = entry.post;
            return BlogPostCard(
              key: ValueKey('${entry.account.id}:${post.author}:${post.id}'),
              entry: entry,
              showAccount: showAccount,
              onTagTap: (tag) {
                final value = tag.startsWith('#') ? tag : '#$tag';
                _query.text = value;
                _query.selection = TextSelection.collapsed(
                  offset: value.length,
                );
                setState(() => _needle = value);
              },
            );
          },
        );
      },
    );

    final suggestionCard = suggestions.isEmpty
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

    final list = xmppSessions.isEmpty
        ? EmptyWorkspaceList(l10n.blogXmppOnly, icon: Icons.rss_feed_outlined)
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

    return WorkspaceList(
      title: l10n.blogs,
      actions: [
        IconButton(
          icon: const Icon(Icons.edit_square),
          tooltip: l10n.newPost,
          onPressed: xmppAccounts.isEmpty ? null : () => unawaited(_compose()),
        ),
        if (desktop)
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
      menuActions: [
        WorkspaceMenuAction(
          icon: Icons.refresh,
          label: l10n.refresh,
          onPressed: () => unawaited(_refresh()),
        ),
      ],
      accounts: xmppAccounts,
      accountId: _accountId,
      onAccountChanged: (id) => setState(() => _accountId = id),
      query: _query,
      hint: l10n.searchBlogs,
      onChanged: (value) => setState(() => _needle = value.trim()),
      onClear: () {
        _query.clear();
        setState(() => _needle = '');
      },
      child: list,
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
