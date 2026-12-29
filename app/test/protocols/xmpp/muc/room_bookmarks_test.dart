// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';
import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/muc/room_bookmarks.dart';

class _Account with RoomBookmarks {}

void main() {
  test(
    'rebinding replaces the bookmark cache and keeps the account subscription',
    () async {
      final account = _Account();
      const first = ConferenceBookmark(jid: 'first@conference.example.org');
      const next = ConferenceBookmark(jid: 'next@conference.example.org');
      account.bindBookmarks([first]);
      expect(account.conferenceBookmark(first.jid)?.jid, first.jid);
      final update = account.bookmarksChanges.first;
      account.bindBookmarks([next]);
      account.notifyBookmarksChanged();
      await update;
      expect(account.conferenceBookmark(first.jid), isNull);
      expect(account.cachedBookmarks.single.jid, next.jid);
    },
  );
}
