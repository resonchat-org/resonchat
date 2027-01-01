// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/blog.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/contacts.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';
import 'package:resonchat/ui_features/blog/xmpp/blog_composer_page.dart';
import 'package:resonchat/ui_features/blog/xmpp/blog_post_card.dart';
import 'package:resonchat/ui_features/blog/xmpp/blogs_page.dart';

final _account = StoredAccount(
  id: 'a',
  config: const XmppConfig('alice@example.org', '', null),
  displayName: 'Alice',
);

class _FakeBlog extends Fake implements XmppBlog {
  final comments = <BlogComment>[];
  final published = <(String, String)>[];
  final follows = <(String, bool)>[];
  final loads = <String>[];
  int refreshes = 0;
  List<BlogPost> posts = [];
  BlogDiscussion discussion = BlogDiscussion.empty;

  @override
  Stream<List<BlogPost>> watchPosts() => Stream.value(posts);

  @override
  Stream<Set<String>> watchFollowing() => Stream.value(const <String>{});

  @override
  Stream<BlogCommentTarget> get commentChanges => const Stream.empty();

  @override
  Future<int> refresh() async {
    refreshes++;
    return 0;
  }

  @override
  Future<bool> setFollowing(String jid, bool follow) async {
    follows.add((jid, follow));
    return true;
  }

  @override
  Future<BlogDiscussion> loadDiscussion(BlogPost post) async {
    loads.add(post.author);
    return discussion;
  }

  @override
  Future<bool> publishComment(BlogPost post, String text) async {
    published.add((post.id, text));
    return true;
  }

  @override
  Future<bool> retractComment(BlogPost post, BlogComment comment) async {
    return true;
  }
}

class _FakeContacts extends Fake implements XmppContacts {
  @override
  Future<bool> hasContact(String jid) async => true;
  _FakeContacts(this.contacts);
  final List<AccountContact> contacts;

  @override
  Stream<List<AccountContact>> watchContacts() => Stream.value(contacts);

  @override
  Stream<List<AccountBookmark>> watchBookmarks() => Stream.value(const []);

  @override
  Stream<List<ContactRequest>> watchRequests() => Stream.value(const []);

  @override
  Stream<List<GroupInvitation>> watchInvitations() => Stream.value(const []);
}

class _FakeSession extends Fake implements XmppSession {
  _FakeSession(this.account, this.blog, this.contacts);

  @override
  final StoredAccount account;
  @override
  final _FakeBlog blog;
  @override
  final _FakeContacts contacts;
  @override
  ConnectionStatus get status => ConnectionStatus.connected;
}

class _FakeHub extends Fake implements AccountHub {
  _FakeHub(this._sessions);
  final List<_FakeSession> _sessions;

  @override
  List<StoredAccount> get accounts => [for (final s in _sessions) s.account];

  @override
  List<XmppSession> get sessions => [..._sessions];

  @override
  int get sessionRevision => _sessions.length;

  @override
  XmppSession? session(String id) =>
      _sessions.where((s) => s.account.id == id).firstOrNull;
}

void main() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

  Future<void> mountDesktop(
    WidgetTester tester,
    _FakeBlog blog, {
    _FakeSession? other,
    bool largeText = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 820);
    addTearDown(tester.view.reset);
    final hub = _FakeHub([
      _FakeSession(_account, blog, _FakeContacts([])),
      ?other,
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountHubProvider.overrideWithValue(hub),
          xmppAvatarProvider.overrideWith((ref, key) => Stream.value(null)),
        ],
        child: MaterialApp(
          locale: Locale(largeText ? 'zh' : 'en'),
          theme: largeText ? AppThemeTokens.dark() : AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(largeText ? 1.3 : 1),
              disableAnimations: largeText,
            ),
            child: child!,
          ),
          home: const BlogsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final post = BlogPost(
    id: 'shared',
    author: 'bob@example.org',
    title: 'First story',
    content: 'A #topic to read',
    published: DateTime.utc(2026, 12, 25, 12),
    linkUrl: 'https://example.org/first',
  );
  testWidgets(
    'desktop opens one reader, filters by tag and switches by keyboard',
    (tester) async {
      final blog = _FakeBlog()
        ..posts = [
          post,
          post.copyWith(
            author: 'carol@example.org',
            title: 'Second story',
            content: 'Another topic',
            linkUrl: 'https://example.org/second',
          ),
        ];
      await mountDesktop(tester, blog);
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byType(BlogPostPreview), findsNWidgets(2));
      expect(blog.loads, isEmpty);
      final row = find.byType(BlogPostPreview).first;
      await tester.tap(row, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.byType(AppMenuCard), findsOneWidget);
      expect(find.text('Copy post link'), findsOneWidget);
      expect(blog.loads, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final divider = find.byType(WorkspaceDivider);
      await tester.tap(find.text(post.title));
      await tester.pumpAndSettle();
      expect(blog.loads, [post.author]);
      expect(
        tester.getCenter(find.byType(BlogPostPreview).first).dx,
        lessThan(tester.getCenter(divider).dx),
      );
      expect(
        tester.getTopLeft(find.text(post.linkUrl!)).dx,
        greaterThan(tester.getCenter(divider).dx),
      );
      expect(
        tester.getSize(find.byType(SelectionArea)).width,
        lessThanOrEqualTo(720),
      );
      await tester.tap(find.text('#topic'));
      await tester.pumpAndSettle();
      expect(find.byType(BlogPostPreview), findsOneWidget);
      expect(blog.loads, [post.author]);
      final search = find.byType(TextField);
      expect(tester.widget<TextField>(search).controller!.text, '#topic');
      await tester.enterText(search, 'second');
      await tester.pumpAndSettle();
      expect(find.text(post.linkUrl!), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('https://example.org/second'), findsOneWidget);
      expect(blog.loads, [post.author, 'carol@example.org']);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(BlogPostCard), findsNothing);
      expect(tester.widget<TextField>(search).controller!.text, 'second');
    },
    variant: desktop,
  );

  testWidgets('desktop preserves an open post across narrow resizes at 130%', (
    tester,
  ) async {
    final blog = _FakeBlog()
      ..posts = [
        post.copyWith(
          author: _account.userId,
          content: List.filled(100, '一行很长的博客正文。').join('\n'),
          attachmentUrl: 'https://example.org/attachment.pdf',
        ),
      ];
    await mountDesktop(tester, blog, largeText: true);
    final divider = find.byType(WorkspaceDivider);
    await tester.drag(divider, const Offset(110, 0));
    await tester.pumpAndSettle();
    final width = tester.getTopLeft(divider).dx;
    expect(width, greaterThan(320));
    await tester.tap(find.text(post.title));
    await tester.pumpAndSettle();
    final reader = find.byType(BlogPostCard);
    final scroll = find
        .descendant(of: reader, matching: find.byType(Scrollable))
        .first;
    await tester.drag(scroll, const Offset(0, -350));
    await tester.pumpAndSettle();
    final offset = tester.state<ScrollableState>(scroll).position.pixels;
    expect(offset, greaterThan(0));
    for (final size in [720.0, 1440.0]) {
      tester.view.physicalSize = Size(size, 580);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(reader, findsOneWidget);
      expect(divider, findsOneWidget);
      expect(tester.state<ScrollableState>(scroll).position.pixels, offset);
    }
    expect(blog.loads, [_account.userId]);
    expect(tester.getTopLeft(divider).dx, width);
    final l10n = tester.element(reader).l10n;
    await tester.tap(find.byTooltip(l10n.moreOptions));
    await tester.pumpAndSettle();
    expect(find.byType(AppMenuCard), findsOneWidget);
    expect(find.text(l10n.editPost), findsOneWidget);
    expect(find.text(l10n.retractPost), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.close));
    await tester.pumpAndSettle();
    expect(reader, findsNothing);
    expect(find.text(post.title), findsOneWidget);
  }, variant: desktop);

  testWidgets('desktop selection is scoped to the filtered account', (
    tester,
  ) async {
    final blog = _FakeBlog()..posts = [post];
    final other = _FakeBlog()..posts = [post.copyWith(title: 'Other copy')];
    await mountDesktop(
      tester,
      blog,
      other: _FakeSession(
        const StoredAccount(
          id: 'b',
          config: XmppConfig('other@example.org', '', null),
          displayName: 'Other',
        ),
        other,
        _FakeContacts([]),
      ),
    );
    await tester.tap(find.text(post.title));
    await tester.pumpAndSettle();
    expect(blog.loads, [post.author]);
    expect(other.loads, isEmpty);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Other'));
    await tester.pumpAndSettle();
    expect(find.byType(BlogPostCard), findsNothing);
    expect(find.text(post.title), findsNothing);
    await tester.tap(find.text('Other copy'));
    await tester.pumpAndSettle();
    expect(other.loads, [post.author]);
  }, variant: desktop);

  testWidgets(
    'blogs feed shows suggestions, posts and expanded actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 820);
      addTearDown(tester.view.reset);

      final post = BlogPost(
        id: 'p1',
        author: 'bob@example.org',
        title: 'A blog post',
        content: 'Hello #rust friends',
        published: DateTime.utc(2026, 12, 25, 12),
        commentsNodeUri: 'xmpp:bob@example.org?;node=urn%3Axmpp%3Amicroblog%3A0%3Acomments%2Fp1',
        linkUrl: 'https://example.org/read',
      );
      final blog = _FakeBlog()
        ..posts = [post]
        ..discussion = const BlogDiscussion(
          comments: [
            BlogComment(
              id: 'c1',
              title: 'Nice!',
              author: 'bob@example.org',
              published: null,
            ),
          ],
          likes: [],
        );
      final contacts = _FakeContacts([
        AccountContact(
          account: _account,
          userId: 'bob@example.org',
          name: 'Bob',
          mutual: true,
          ref: const ChatRef(accountId: 'a', conversationId: 'bob@example.org'),
        ),
      ]);
      final session = _FakeSession(_account, blog, contacts);
      final hub = _FakeHub([session]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountHubProvider.overrideWithValue(hub),
            xmppAvatarProvider.overrideWith((ref, key) => Stream.value(null)),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const BlogsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Blogs'), findsOneWidget);
      expect(find.text('Suggestions'), findsOneWidget);
      expect(find.text('Bob'), findsWidgets);
      final split = find.byType(WorkspaceDivider).evaluate().isNotEmpty;
      expect(find.text('A blog post'), findsOneWidget);
      if (split) {
        expect(
          tester.getCenter(find.text('Posts')).dy,
          tester.getCenter(find.text('Suggestions')).dy,
        );
        await tester.tap(find.text('A blog post'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Suggestions'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'nobody');
        await tester.pumpAndSettle();
        expect(find.text('No matches'), findsOneWidget);
        expect(find.byType(BlogPostCard), findsOneWidget);
        await tester.enterText(find.byType(TextField), '');
        await tester.pumpAndSettle();
      }
      expect(find.text('Follow'), findsOneWidget);

      await tester.tap(find.text('Follow'));
      await tester.pumpAndSettle();
      expect(blog.follows, contains(('bob@example.org', true)));

      if (split) {
        await tester.tap(find.text('Posts'));
        await tester.pumpAndSettle();
        expect(blog.loads, [post.author]);
      } else {
        await tester.tap(find.text('Hello #rust friends'));
        await tester.pumpAndSettle();
      }
      expect(find.text('https://example.org/read'), findsOneWidget);
      expect(find.text('Comment'), findsOneWidget);
      expect(find.text('Forward'), findsOneWidget);
      expect(find.text('#rust'), findsOneWidget);
      expect(find.text('Nice!'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.favorite_border));
      await tester.pumpAndSettle();
      expect(blog.published, contains(('p1', '♥')));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  testWidgets('blogs fit a narrow phone at 130% text without overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
    final post = BlogPost(
      id: 'p1',
      author: 'bob@example.org',
      title: 'A longer post title that wraps',
      content: 'A paragraph of text with a #hashtag and some more words.',
      published: DateTime.utc(2026, 12, 25, 12),
      commentsNodeUri: 'xmpp:bob@example.org?;node=urn%3Axmpp%3Amicroblog%3A0%3Acomments%2Fp1',
      linkUrl: 'https://example.org/a/very/long/path',
    );
    final blog = _FakeBlog()..posts = [post];
    final contacts = _FakeContacts([
      AccountContact(
        account: _account,
        userId: 'bob@example.org',
        name: 'Bob',
        mutual: true,
        ref: const ChatRef(accountId: 'a', conversationId: 'bob@example.org'),
      ),
    ]);
    final hub = _FakeHub([_FakeSession(_account, blog, contacts)]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountHubProvider.overrideWithValue(hub),
          xmppAvatarProvider.overrideWith((ref, key) => Stream.value(null)),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: ThemeData.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: const BlogsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final l = tester.element(find.byType(BlogsPage)).l10n;
    expect(find.byTooltip(l.moreOptions), findsNothing);
    final refreshes = blog.refreshes;
    await tester.tap(find.byTooltip(l.refresh));
    await tester.pumpAndSettle();
    expect(blog.refreshes, refreshes + 1);
    await tester.tap(find.textContaining('A paragraph of text'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Comment'), findsOneWidget);
  });

  testWidgets('composer pre-fills an edited post and validates fields', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 900);
    addTearDown(tester.view.reset);

    final hub = AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);

    final editing = BlogPost(
      id: 'p1',
      author: 'alice@example.org',
      title: 'Original title',
      content: 'Original **content**',
      published: DateTime.utc(2026, 12, 25),
      linkUrl: 'https://example.org',
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BlogComposerPage(accountId: 'a', editing: editing),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Edit post'), findsOneWidget);
    expect(
      find.textContaining('Blog posts are not end-to-end encrypted yet.'),
      findsOneWidget,
    );
    expect(find.text('Original title'), findsOneWidget);
    expect(find.text('Original **content**'), findsOneWidget);
    expect(find.text('https://example.org'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Attach image'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Attach file'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'not a link');
    await tester.tap(find.widgetWithText(FilledButton, 'Publish'));
    await tester.pumpAndSettle();
    expect(find.text('Enter an http:// or https:// link.'), findsOneWidget);
  });
}
