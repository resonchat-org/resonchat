// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/blog.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';
import 'package:resonchat/ui_features/blog/blog_composer_page.dart';
import 'package:resonchat/ui_features/blog/blogs_page.dart';

final _account = StoredAccount(
  id: 'a',
  config: const XmppConfig('alice@example.org', '', null),
  displayName: 'Alice',
);

class _FakeBlog extends Fake implements XmppBlog {
  final comments = <BlogComment>[];
  final published = <(String, String)>[];
  final follows = <(String, bool)>[];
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
  Future<BlogDiscussion> loadDiscussion(BlogPost post) async => discussion;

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

class _FakeContacts extends Fake implements ContactService {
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

class _FakeDb extends Fake implements AppDatabase {
  @override
  Future<RosterEntry?> rosterEntry(String jid) async => RosterEntry(
    jid: jid,
    name: 'Bob',
    subscription: 'both',
    ask: '',
    groups: '',
  );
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
  final AppDatabase db = _FakeDb();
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
  testWidgets('blogs feed shows suggestions, posts and expanded actions', (
    tester,
  ) async {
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
    expect(find.text('Follow'), findsOneWidget);
    expect(find.text('A blog post'), findsOneWidget);
    expect(find.text('Hello #rust friends'), findsOneWidget);

    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(blog.follows, contains(('bob@example.org', true)));

    await tester.tap(find.text('Hello #rust friends'));
    await tester.pumpAndSettle();
    expect(find.text('https://example.org/read'), findsOneWidget);
    expect(find.text('Comment'), findsOneWidget);
    expect(find.text('Forward'), findsOneWidget);
    expect(find.text('#rust'), findsOneWidget);
    expect(find.text('Nice!'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.favorite_border));
    await tester.pumpAndSettle();
    expect(blog.published, contains(('p1', '♥')));
  });

  testWidgets('blogs explains that only XMPP accounts have blogs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 760);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [accountHubProvider.overrideWithValue(_FakeHub([]))],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const BlogsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Blogs are available for XMPP accounts.'), findsOneWidget);
    final compose = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.edit_square),
    );
    expect(compose.onPressed, isNull);
  });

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
