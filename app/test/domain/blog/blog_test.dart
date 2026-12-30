// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/blog/blog.dart';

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
