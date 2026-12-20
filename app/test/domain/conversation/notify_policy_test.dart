// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/domain/conversation/notify_policy.dart';
import 'package:resonchat/domain/conversation/visibility.dart';

void main() {
  test('only the foreground chat at its latest message suppresses alerts', () {
    final visibility = ConversationVisibility();
    visibility.show('one', atLatest: false);
    expect(visibility.isReading('one'), isFalse);
    visibility.show('two', atLatest: true);
    visibility.hide('one');
    expect(visibility.isReading('two'), isTrue);
    expect(visibility.isReading('one'), isFalse);
    visibility.foreground = false;
    expect(visibility.isReading('two'), isFalse);
  });

  const alice = NotifyIdentity(jid: 'alice@example.org/phone');
  const roomAlice = NotifyIdentity(
    jid: 'room@conference.example.org/phone',
    nickname: 'alice',
  );
  const zoe = NotifyIdentity(jid: 'zoe@example.org/phone', nickname: 'zoe');
  const zoeNoNick = NotifyIdentity(jid: 'zoe@example.org/phone');

  NotifyPolicy sweep(int bits, {String body = 'see you soon'}) => NotifyPolicy(
    sender: roomAlice,
    me: zoe,
    body: body,
    muted: (bits & 1) != 0,
    archived: (bits & 2) != 0,
    exceptSender: (bits & 4) != 0,
    isGroup: (bits & 8) != 0,
    carbon: (bits & 16) != 0,
    undecryptable: (bits & 32) != 0,
    blocked: (bits & 64) != 0,
    appInForeground: (bits & 128) != 0,
    reading: (bits & 256) != 0,
    alwaysNotify: (bits & 512) == 0,
  );

  test(
    'notification priority, unread count and preview agree across settings',
    () {
      for (final body in ['see you soon', 'zoe: are you there?', '   ']) {
        for (var bits = 0; bits < 1024; bits++) {
          final p = sweep(bits, body: body);
          final reason = 'flags=$bits, body="$body"';
          final d = decide(p);
          final unread = !p.blocked && !p.carbon && !p.reading && !p.archived;
          final highlight =
              p.isGroup && body.startsWith('zoe') && !p.undecryptable;
          final post =
              unread &&
              (!p.muted || p.exceptSender) &&
              !p.appInForeground &&
              (p.alwaysNotify || highlight || p.exceptSender);
          expect(d.countsAsUnread, unread, reason: reason);
          expect(
            d.notificationBody,
            post ? previewText(p) : null,
            reason: reason,
          );
          if (p.blocked || p.carbon || p.undecryptable || body.trim().isEmpty) {
            expect(previewText(p), kNoPreviewText, reason: reason);
          }
          final expectedReason = switch (p) {
            NotifyPolicy(blocked: true) => NotifyReason.blocked,
            NotifyPolicy(carbon: true) => NotifyReason.carbon,
            NotifyPolicy(reading: true) => NotifyReason.readingThisConversation,
            NotifyPolicy(archived: true) => NotifyReason.archived,
            NotifyPolicy(muted: true, exceptSender: false) =>
              NotifyReason.muted,
            NotifyPolicy(alwaysNotify: false, exceptSender: false)
                when !highlight =>
              NotifyReason.notHighlighted,
            NotifyPolicy(appInForeground: true) => NotifyReason.appInForeground,
            NotifyPolicy(undecryptable: true) => NotifyReason.undecryptable,
            NotifyPolicy(alwaysNotify: false) when highlight =>
              NotifyReason.highlighted,
            _ => NotifyReason.incoming,
          };
          expect(d.reason, expectedReason, reason: reason);
        }
      }
    },
  );

  test('a private room message can highlight without text', () {
    const p = NotifyPolicy(
      sender: roomAlice,
      me: zoe,
      isGroup: true,
      privateMessage: true,
      alwaysNotify: false,
    );
    expect(decide(p).notificationBody, isNotNull);
    expect(decide(p).reason, NotifyReason.highlighted);
  });

  test(
    'mentions use word boundaries, literal nicknames and the bare localpart',
    () {
      final names = highlightNamesFor(nickname: 'z.e', meJid: zoeNoNick.jid);
      for (final body in ['@Z.E!', 'hey zoe,', 'Zoe']) {
        expect(bodyHighlightsNick(body, names), isTrue, reason: body);
      }
      for (final body in ['zoey', 'azoe', 'zxe', 'phone', '']) {
        expect(bodyHighlightsNick(body, names), isFalse, reason: body);
      }
      expect(
        bodyHighlightsNick('abc', highlightNamesFor(nickname: ' ')),
        isFalse,
      );
      expect(
        mentionsUser(const NotifyPolicy(sender: alice, me: zoe, body: 'zoe')),
        isFalse,
      );
    },
  );

  test('a notification uses one line and includes the group sender', () {
    for (final (sender, group, line) in [
      (roomAlice, true, 'alice: a b'),
      (alice, true, 'alice: a b'),
      (alice, false, 'a b'),
    ]) {
      final p = NotifyPolicy(
        sender: sender,
        me: zoe,
        isGroup: group,
        body: ' a\n b ',
      );
      expect(decide(p).notificationBody, line);
    }
    final capped = previewText(
      NotifyPolicy(sender: roomAlice, me: zoe, isGroup: true, body: 'x' * 80),
    );
    expect(capped, hasLength(80));
    expect(capped, endsWith('…'));
  });

  test('a preview cannot cut a non-BMP character in half', () {
    final prefix = 'a' * (kMaxPreviewLength - 2);
    expect(
      previewText(NotifyPolicy(sender: alice, me: zoe, body: '$prefix😀!')),
      '$prefix…',
    );
  });

  group('Still notify', () {
    test('a listed sender gets through notify-never', () {
      final d = decide(
        const NotifyPolicy(
          sender: roomAlice,
          me: zoe,
          body: 'hello',
          isGroup: true,
          muted: true,
          exceptSender: true,
        ),
      );
      expect(d.notificationBody, isNotNull);
      expect(d.reason, NotifyReason.incoming);
    });

    test('a listed sender gets through highlight-only without a mention', () {
      final d = decide(
        const NotifyPolicy(
          sender: roomAlice,
          me: zoe,
          body: 'hello',
          isGroup: true,
          alwaysNotify: false,
          exceptSender: true,
        ),
      );
      expect(d.notificationBody, isNotNull);
      expect(d.reason, NotifyReason.incoming);
    });

    test('a block still beats Still notify', () {
      final d = decide(
        const NotifyPolicy(
          sender: roomAlice,
          me: zoe,
          body: 'zoe: hi',
          isGroup: true,
          muted: true,
          blocked: true,
          exceptSender: true,
        ),
      );
      expect(d.reason, NotifyReason.blocked);
      expect(d.notificationBody, isNull);
    });
  });
}
