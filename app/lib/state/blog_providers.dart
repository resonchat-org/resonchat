// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Riverpod views of the per-account XEP-0277 feeds and follow state.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/domain/blog/blog_store.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

int _compareBlogEntries(BlogPostEntry a, BlogPostEntry b) {
  final byTime = b.post.published.compareTo(a.post.published);
  if (byTime != 0) return byTime;
  final byAuthor = a.post.author.toLowerCase().compareTo(
    b.post.author.toLowerCase(),
  );
  if (byAuthor != 0) return byAuthor;
  final byId = a.post.id.compareTo(b.post.id);
  if (byId != 0) return byId;
  return a.account.id.compareTo(b.account.id);
}

/// Unified feed across every active XMPP account, newest post first.
final blogPostsProvider = StreamProvider<List<BlogPostEntry>>((ref) {
  final sessions = ref
      .watch(activeSessionsProvider)
      .whereType<XmppSession>()
      .toList();
  if (sessions.isEmpty) return Stream.value(const <BlogPostEntry>[]);
  return mergeAccountRows<BlogPostEntry>(
    sessions.map(
      (session) => session.blog.watchPosts().map(
        (posts) => [
          for (final post in posts)
            BlogPostEntry(account: session.account, post: post),
        ],
      ),
    ),
    _compareBlogEntries,
  );
});

/// Followed blog bare JIDs (case-folded) for one account.
final blogFollowingProvider = StreamProvider.autoDispose
    .family<Set<String>, String>((ref, accountId) {
      final session = ref.watch(accountSessionProvider(accountId));
      if (session is! XmppSession) return Stream.value(const <String>{});
      return session.blog.watchFollowing();
    });

/// Mutual contacts whose blog has not been followed yet.
final blogSuggestionsProvider = Provider.autoDispose
    .family<List<BlogFollowSuggestion>, String>((ref, accountId) {
      final session = ref.watch(accountSessionProvider(accountId));
      if (session is! XmppSession) return const <BlogFollowSuggestion>[];
      final follows =
          ref.watch(blogFollowingProvider(accountId)).value ?? const <String>{};
      final roster = ref.watch(rosterProvider).value ?? const [];
      return [
        for (final contact in roster)
          if (contact.account.id == accountId &&
              contact.mutual &&
              !follows.contains(normalizeBlogJid(contact.userId)))
            BlogFollowSuggestion(
              account: contact.account,
              jid: contact.userId,
              name: contact.name,
            ),
      ];
    });
