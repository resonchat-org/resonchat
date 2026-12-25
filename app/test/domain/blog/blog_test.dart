// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/domain/blog/blog_store.dart';

void main() {
  final post = BlogPost(
    id: 'p1',
    author: 'alice@example.org',
    title: 'Hello',
    content: 'Body #rust',
    published: DateTime.utc(2026, 12, 25, 12),
    commentsNodeUri: 'xmpp:alice@example.org?;node=urn%3Axmpp%3Amicroblog%3A0%3Acomments%2Fp1',
    attachmentUrl: 'https://files.example.org/a.png',
    attachmentType: 'image/png',
    linkUrl: 'https://example.org',
  );

  test('blog post JSON round-trips and rejects malformed entries', () {
    final decoded = BlogPost.fromJson(post.toJson());
    expect(decoded, post);
    expect(BlogPost.fromJson({'id': 'x'}), isNull);
    expect(
      BlogPost.fromJson({
        'id': 'x',
        'author': 'a@b',
        'published': 'not-a-date',
      }),
      isNull,
    );
  });

  test('cache encoding sorts newest first and drops duplicate identities', () {
    final older = post.copyWith(id: 'p2', published: DateTime.utc(2025));
    final duplicate = post.copyWith(title: 'changed');
    final list = decodeBlogPosts(encodeBlogPosts([older, post, duplicate]));
    expect(list.map((p) => p.id), ['p1', 'p2']);
    expect(list.first.title, 'Hello');
    expect(decodeBlogPosts('not json'), isEmpty);
    expect(decodeBlogPosts('{"a": 1}'), isEmpty);
  });

  test('cache encoding keeps the newest posts under the cap', () {
    final posts = [
      for (var i = 0; i < kMaxCachedBlogPosts + 5; i++)
        post.copyWith(
          id: 'p$i',
          published: DateTime.utc(2026).add(Duration(minutes: i)),
        ),
    ];
    final decoded = decodeBlogPosts(encodeBlogPosts(posts));
    expect(decoded, hasLength(kMaxCachedBlogPosts));
    expect(decoded.first.id, 'p${kMaxCachedBlogPosts + 4}');
    expect(decoded.last.id, 'p5');
  });

  test('follows are normalised, de-duplicated and sorted', () {
    final encoded = encodeBlogFollows([
      'Alice@Example.org',
      'alice@example.org/phone',
      'xmpp:bob@example.org',
      'not-a-jid',
    ]);
    expect(decodeBlogFollows(encoded), {
      'alice@example.org',
      'bob@example.org',
    });
    expect(decodeBlogFollows('[]'), isEmpty);
    expect(decodeBlogFollows('bad'), isEmpty);
  });

  test('comments target and share URI are derived from the post', () {
    expect(blogCommentTarget(post.commentsNodeUri), (
      jid: 'alice@example.org',
      node: 'urn:xmpp:microblog:0:comments/p1',
    ));
    expect(blogCommentTarget(null), isNull);
    expect(blogCommentTarget('https://example.org'), isNull);
    expect(
      blogPostShareUri(post),
      'xmpp:alice@example.org?;node=urn:xmpp:microblog:0;item=p1',
    );
  });

  test('image attachment detection covers MIME type and extension', () {
    expect(post.hasImage, isTrue);
    final byExtension = post.copyWith(attachmentType: '');
    expect(byExtension.hasImage, isTrue);
    final file = post.copyWith(
      attachmentUrl: 'https://files.example.org/a.pdf',
      attachmentType: 'application/pdf',
    );
    expect(file.hasImage, isFalse);
    expect(file.hasAttachment, isTrue);
    expect(post.copyWith(clearAttachment: true).hasAttachment, isFalse);
  });
}
