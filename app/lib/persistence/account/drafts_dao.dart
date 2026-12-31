// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';

class DraftsDao extends DatabaseAccessor<AccountDatabase> {
  DraftsDao(super.db);

  // The page can reopen while the original composer is still handing off
  // its draft. Wait for the local transaction, never for XMPP delivery.
  final _draftHandoffs = <String, Set<Completer<void>>>{};

  void Function() beginDraftHandoff(String chatJid) {
    final done = Completer<void>();
    final pending = _draftHandoffs.putIfAbsent(chatJid, () => {});
    pending.add(done);
    return () {
      if (!pending.remove(done)) return;
      if (pending.isEmpty) _draftHandoffs.remove(chatJid);
      done.complete();
    };
  }

  Future<void> _awaitDraftHandoff(String chatJid) async {
    while (_draftHandoffs.containsKey(chatJid)) {
      await _draftHandoffs[chatJid]!.first.future;
    }
  }

  /// The draft for [chatJid], or null when the box is empty.
  ///
  /// Kept in the database rather than in the text field's controller: the field
  /// dies with the page, and the whole point of a draft is that it survives
  /// leaving and coming back.
  Future<String?> draft(String chatJid) async {
    if (chatJid.trim().isEmpty) return null;
    await _awaitDraftHandoff(chatJid);
    final value = await attachedDatabase.metadataDao.metaValue(
      'draft:$chatJid',
    );
    return value == null || value.isEmpty ? null : value;
  }

  // A private draft is one atomic value in a separate slot. Older readers
  // must never restore its text alone into an ordinary room composer.
  // A leading slash cannot start a JID; a suffix could alias a full JID.
  String _privateDraftKey(String chat) => 'draft:/pm/$chat';

  Future<({String text, String? route})?> xmppDraft(String chat) async {
    if (chat.trim().isEmpty) return null;
    await _awaitDraftHandoff(chat);
    // Both slots must be read in the same snapshot, even if a submission or
    // a change of recipient finishes while the page is being reopened.
    final key = 'draft:$chat';
    final privateKey = _privateDraftKey(chat);
    final rows = await (select(
      attachedDatabase.meta,
    )..where((m) => m.key.isIn([key, privateKey]))).get();
    final text = rows.where((row) => row.key == key).firstOrNull?.value;
    final raw = rows.where((row) => row.key == privateKey).firstOrNull?.value;
    if (raw == null) return text == null ? null : (text: text, route: null);
    if (jsonDecode(raw) case [final String route, final String body]) {
      return (text: body, route: route);
    }
    throw const FormatException('Invalid private draft');
  }

  Future<void> setXmppDraft(String chat, String? text, {String? route}) =>
      transaction(() async {
        if (chat.trim().isEmpty) return;
        if (route != null && text != null && text.trim().isNotEmpty) {
          await attachedDatabase.metadataDao.setMetaValue(
            _privateDraftKey(chat),
            jsonEncode([route, text]),
          );
          await setDraft(chat, null);
        } else {
          await attachedDatabase.metadataDao.deleteMetaValue(
            _privateDraftKey(chat),
          );
          await setDraft(chat, text);
        }
      });

  Future<void> setDraft(String chatJid, String? text) {
    if (chatJid.trim().isEmpty) return Future.value();
    final key = 'draft:$chatJid';
    return text == null || text.trim().isEmpty
        ? attachedDatabase.metadataDao.deleteMetaValue(key)
        : attachedDatabase.metadataDao.setMetaValue(key, text);
  }

  /// A slow send must not erase text entered for the next message.
  Future<void> clearSentDraft(
    String chatJid,
    String sent, {
    String? route,
  }) async {
    final key = route == null ? 'draft:$chatJid' : _privateDraftKey(chatJid);
    final value = route == null ? sent : jsonEncode([route, sent]);
    await (delete(
      attachedDatabase.meta,
    )..where((m) => m.key.equals(key) & m.value.equals(value))).go();
  }

  /// A cancelled submission must never replace a newer draft.
  Future<void> restoreUnsentDraft(
    String chatJid,
    String text, {
    String? route,
  }) async {
    if (chatJid.trim().isEmpty || text.trim().isEmpty) return;
    final normal = 'draft:$chatJid';
    final private = _privateDraftKey(chatJid);
    await transaction(() async {
      // Insert-or-ignore protects the same slot. A newer draft addressed to a
      // different audience must also win over a late cancellation.
      if (await attachedDatabase.metadataDao.metaValue(
            route == null ? private : normal,
          ) !=
          null) {
        return;
      }
      await into(attachedDatabase.meta).insert(
        MetaCompanion(
          key: Value(route == null ? normal : private),
          value: Value(route == null ? text : jsonEncode([route, text])),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    });
  }
}
