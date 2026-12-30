// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// JSON persistence helpers for the offline blog cache and followed JIDs.
// Kept free of Drift/Flutter so storage rules can be tested directly.

import 'dart:convert';

import 'package:resonchat/domain/blog/blog.dart';

const String blogPostsMetaKey = 'blog_posts:v1';
const String blogFollowsMetaKey = 'blog_follows:v1';

/// Upper bound for the local feed cache. Older posts remain on the server and
/// are fetched again by refresh.
const int kMaxCachedBlogPosts = 500;

String encodeBlogPosts(Iterable<BlogPost> posts) {
  final sorted = posts.toList()..sort(compareBlogPosts);
  return jsonEncode([
    for (final post in sorted.take(kMaxCachedBlogPosts)) post.toJson(),
  ]);
}

List<BlogPost> decodeBlogPosts(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const <BlogPost>[];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <BlogPost>[];
    final out = <BlogPost>[];
    for (final item in decoded) {
      final post = BlogPost.fromJson(item);
      if (post == null) continue;
      if (out.any((p) => p.sameIdentity(post.author, post.id))) continue;
      out.add(post);
    }
    out.sort(compareBlogPosts);
    return out;
  } catch (_) {
    return const <BlogPost>[];
  }
}

String encodeBlogFollows(Iterable<String> jids) {
  final set = <String>{};
  for (final raw in jids) {
    final key = normalizeBlogJid(raw);
    if (key != null) set.add(key);
  }
  final sorted = set.toList()..sort();
  return jsonEncode(sorted);
}

Set<String> decodeBlogFollows(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const <String>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <String>{};
    return {
      for (final item in decoded)
        if (item is String) ?normalizeBlogJid(item),
    };
  } catch (_) {
    return const <String>{};
  }
}
