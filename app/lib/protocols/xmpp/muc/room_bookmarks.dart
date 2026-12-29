// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

final _log = Logger('RoomBookmarks');

/// The change stream belongs to the account. The manager belongs to one stream.
mixin RoomBookmarks {
  BookmarksManager? _bookmarks;

  /// Fires when XEP-0402 / legacy bookmarks change (fetch, push, publish).
  final _bookmarksChanges = StreamController<void>.broadcast();
  Stream<void> get bookmarksChanges => _bookmarksChanges.stream;

  /// Current bookmark cache (seeded from local DB, then refreshed by PEP).
  List<ConferenceBookmark> get cachedBookmarks =>
      _bookmarks?.bookmarks ?? const [];

  ConferenceBookmark? conferenceBookmark(String roomJid) =>
      _bookmarks?.bookmarkFor(roomJid);

  BookmarksManager bindBookmarks(List<ConferenceBookmark> initial) =>
      _bookmarks = BookmarksManager()..seedCache(initial);

  void notifyBookmarksChanged() => _bookmarksChanges.add(null);

  /// Fetches PEP bookmarks (XEP-0402, else legacy conversion).
  Future<List<ConferenceBookmark>> fetchBookmarks() async {
    final bm = _bookmarks;
    if (bm == null) return const [];
    // Login awaits the database update before joining rooms.
    final result = await bm.fetch(notify: false);
    if (result.isType<PubSubError>()) {
      _log.info('fetchBookmarks failed: ${result.get<PubSubError>()}');
      return bm.bookmarks;
    }
    return result.get<List<ConferenceBookmark>>();
  }

  /// Publishes / updates one conference bookmark (autojoin by default).
  Future<bool> publishConferenceBookmark({
    required String roomJid,
    String? name,
    String? nick,
    bool autoJoin = true,
  }) async {
    final bm = _bookmarks;
    if (bm == null) return false;
    final existing =
        bm.bookmarkFor(roomJid) ?? ConferenceBookmark(jid: roomJid);
    final result = await bm.publish(
      existing.copyWith(name: name, nick: nick, autoJoin: autoJoin),
    );
    if (result.isType<PubSubError>()) {
      _log.info('publishBookmark failed: ${result.get<PubSubError>()}');
      return false;
    }
    return true;
  }

  /// Removes a conference bookmark.
  Future<bool> retractConferenceBookmark(String roomJid) async {
    final bm = _bookmarks;
    if (bm == null) return false;
    final result = await bm.retract(roomJid);
    if (result.isType<PubSubError>()) {
      _log.info('retractBookmark failed: ${result.get<PubSubError>()}');
      return false;
    }
    return true;
  }
}
