// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans.dart'
    show prefPeertransAdminsOnlyKey;
import 'package:resonchat/translate/translation_prefs.dart';

class TranslationsDao extends DatabaseAccessor<AccountDatabase> {
  TranslationsDao(super.db);

  // Older grants covered foreign messages only. They cannot authorize
  // sending all visible incoming text to the translation service.
  static const _scope = 'visible:';
  String _choiceKey(String chatId) => 'chat_translation:$chatId';

  Future<ChatTranslationChoice> chatTranslationChoice(String chatId) async {
    final value = await attachedDatabase.metadataDao.metaValue(
      _choiceKey(chatId),
    );
    if (value != null && value.startsWith(_scope)) {
      final revision = value.substring(_scope.length);
      if (TranslationPrefs.isValidRevision(revision)) {
        return ChatTranslationChoice.enabled(revision);
      }
    }
    return const ChatTranslationChoice.disabled();
  }

  Future<void> setChatTranslationChoice(
    String chatId,
    ChatTranslationChoice choice,
  ) {
    final revision = choice.enabledRevision;
    final metadata = attachedDatabase.metadataDao;
    if (revision != null && TranslationPrefs.isValidRevision(revision)) {
      return metadata.setMetaValue(_choiceKey(chatId), '$_scope$revision');
    }
    return clearChatTranslationChoice(chatId);
  }

  Future<void> clearChatTranslationChoice(String chatId) =>
      attachedDatabase.metadataDao.deleteMetaValue(_choiceKey(chatId));

  Stream<List<MessageTranslation>> watchMessageTranslations(String chatJid) {
    return (select(
      attachedDatabase.messageTranslations,
    )..where((t) => t.chatJid.equals(chatJid))).watch();
  }

  /// Writes [rows] for one message, leaving a locally kept original in place.
  ///
  /// Other language rows for this stanza are replaced, so a later copy of the
  /// same message (a reflection, a carbon, an archive) can fill in
  /// translations without erasing the text the user typed.
  Future<void> upsertInboundTranslations({
    required String chatJid,
    required String stanzaId,
    required List<
      ({String lang, String body, String sourceLang, String engine})
    >
    rows,
    required String keepLang,
  }) {
    return transaction(() async {
      if (stanzaId.isEmpty || rows.isEmpty) return;
      await (delete(attachedDatabase.messageTranslations)..where(
            (t) =>
                t.chatJid.equals(chatJid) &
                t.stanzaId.equals(stanzaId) &
                t.lang.equals(keepLang).not(),
          ))
          .go();
      final fresh = [
        for (final row in rows)
          if (row.lang != keepLang &&
              row.lang.isNotEmpty &&
              row.body.trim().isNotEmpty)
            row,
      ];
      if (fresh.isEmpty) return;
      await batch((b) {
        b.insertAll(attachedDatabase.messageTranslations, [
          for (final row in fresh)
            MessageTranslationsCompanion.insert(
              chatJid: chatJid,
              stanzaId: stanzaId,
              lang: row.lang,
              body: row.body,
              sourceLang: Value(row.sourceLang),
              engine: Value(row.engine),
            ),
        ]);
      });
    });
  }

  /// Replaces every translation stored for one message.
  Future<void> replaceMessageTranslations({
    required String chatJid,
    required String stanzaId,
    required List<
      ({String lang, String body, String sourceLang, String engine})
    >
    rows,
  }) {
    return transaction(() async {
      if (stanzaId.isEmpty) return;
      await deleteTranslations(chatJid, stanzaId);
      if (rows.isEmpty) return;
      await batch((b) {
        b.insertAll(attachedDatabase.messageTranslations, [
          for (final row in rows)
            MessageTranslationsCompanion.insert(
              chatJid: chatJid,
              stanzaId: stanzaId,
              lang: row.lang,
              body: row.body,
              sourceLang: Value(row.sourceLang),
              engine: Value(row.engine),
            ),
        ]);
      });
    });
  }

  /// Upserts one peertrans candidate and returns all candidates for that parent/lang.
  Future<List<PeerTransCandidate>> upsertPeerTransCandidate({
    required String chatJid,
    required String parentId,
    required String lang,
    required String body,
    required int priority,
    required String sender,
    required String supplementId,
    required DateTime timestamp,
  }) async {
    if (chatJid.isEmpty ||
        parentId.isEmpty ||
        lang.isEmpty ||
        supplementId.isEmpty ||
        body.trim().isEmpty) {
      return const [];
    }
    await into(attachedDatabase.peerTransCandidates).insertOnConflictUpdate(
      PeerTransCandidatesCompanion.insert(
        chatJid: chatJid,
        parentId: parentId,
        lang: lang,
        body: body,
        priority: priority,
        sender: sender,
        supplementId: supplementId,
        timestamp: timestamp,
      ),
    );
    return (select(attachedDatabase.peerTransCandidates)..where(
          (t) =>
              t.chatJid.equals(chatJid) &
              t.parentId.equals(parentId) &
              t.lang.equals(lang),
        ))
        .get();
  }

  /// Candidates for [parentId] from a given [sender] (same-sender first-wins).
  Future<List<PeerTransCandidate>> peerTransCandidatesForSender({
    required String chatJid,
    required String parentId,
    required String lang,
    required String sender,
  }) {
    return (select(attachedDatabase.peerTransCandidates)..where(
          (t) =>
              t.chatJid.equals(chatJid) &
              t.parentId.equals(parentId) &
              t.lang.equals(lang) &
              t.sender.equals(sender),
        ))
        .get();
  }

  Future<PeerTransCandidate?> peerTransBySupplementId(
    String chatJid,
    String supplementId,
    String lang,
  ) {
    return (select(attachedDatabase.peerTransCandidates)..where(
          (t) =>
              t.chatJid.equals(chatJid) &
              t.supplementId.equals(supplementId) &
              t.lang.equals(lang),
        ))
        .getSingleOrNull();
  }

  Future<void> storePendingPeerTrans({
    required String chatJid,
    required String parentId,
    required String lang,
    required String body,
    required int priority,
    required String sender,
    required String supplementId,
    required DateTime timestamp,
  }) {
    return into(attachedDatabase.pendingPeerTrans).insert(
      PendingPeerTransCompanion.insert(
        chatJid: chatJid,
        parentId: parentId,
        lang: lang,
        body: body,
        priority: priority,
        sender: sender,
        supplementId: supplementId,
        timestamp: timestamp,
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<List<PendingPeerTran>> takePendingPeerTransForParent({
    required String chatJid,
    required String parentId,
  }) {
    return transaction(() async {
      final rows =
          await (select(attachedDatabase.pendingPeerTrans)..where(
                (t) => t.chatJid.equals(chatJid) & t.parentId.equals(parentId),
              ))
              .get();
      if (rows.isNotEmpty) {
        await (delete(attachedDatabase.pendingPeerTrans)..where(
              (t) => t.chatJid.equals(chatJid) & t.parentId.equals(parentId),
            ))
            .go();
      }
      return rows;
    });
  }

  /// Writes the peertrans display winner into [messageTranslations].
  ///
  /// [parentId] is the XEP-0461 reply id (often the MUC room stanza-id). The
  /// row is keyed by the parent's stored [Messages.stanzaId] (usually
  /// origin-id), which is what the chat UI looks up.
  Future<void> applyPeerTransWinner({
    required String chatJid,
    required String parentId,
    required String lang,
    required String? body,
    String sourceLang = '',
    String engine = 'peertrans',
    String by = '',
  }) {
    return transaction(() async {
      final parent = await attachedDatabase.messagesDao.messageAddressedInChat(
        chatJid,
        parentId,
      );
      final key = (parent != null && parent.stanzaId.isNotEmpty)
          ? parent.stanzaId
          : parentId;
      await (delete(attachedDatabase.messageTranslations)..where(
            (t) =>
                t.chatJid.equals(chatJid) &
                t.stanzaId.equals(key) &
                t.lang.equals(lang),
          ))
          .go();
      // Drop a stale row keyed by the raw reply id when it differs from [key]
      // (pre-fix writes used the room stanza-id directly).
      if (key != parentId) {
        await (delete(attachedDatabase.messageTranslations)..where(
              (t) =>
                  t.chatJid.equals(chatJid) &
                  t.stanzaId.equals(parentId) &
                  t.lang.equals(lang),
            ))
            .go();
      }
      if (body == null || body.trim().isEmpty) return;
      await into(attachedDatabase.messageTranslations).insert(
        MessageTranslationsCompanion.insert(
          chatJid: chatJid,
          stanzaId: key,
          lang: lang,
          body: body,
          sourceLang: Value(sourceLang),
          engine: Value(engine.isEmpty ? 'peertrans' : engine),
          by: Value(by),
        ),
      );
    });
  }

  /// Translations are keyed by the stored origin id, even for room messages.
  /// An edit or retraction invalidates both the displayed translation and
  /// the candidates that could otherwise restore it during the next vote.
  Future<void> invalidateMessageTranslations(Message row) async {
    final ids = {row.stanzaId, row.roomStanzaId}..remove('');
    if (ids.isEmpty) return;
    await (delete(
      attachedDatabase.messageTranslations,
    )..where((t) => t.chatJid.equals(row.chatJid) & t.stanzaId.isIn(ids))).go();
    await (delete(
      attachedDatabase.peerTransCandidates,
    )..where((t) => t.chatJid.equals(row.chatJid) & t.parentId.isIn(ids))).go();
    await (delete(
      attachedDatabase.pendingPeerTrans,
    )..where((t) => t.chatJid.equals(row.chatJid) & t.parentId.isIn(ids))).go();
  }

  Future<void> deleteTranslations(String chatJid, String eventId) async {
    if (eventId.isEmpty) return;
    await (delete(
          attachedDatabase.messageTranslations,
        )..where((t) => t.chatJid.equals(chatJid) & t.stanzaId.equals(eventId)))
        .go();
  }

  /// When true, only MUC owner/admin peertrans is merged.
  Future<bool> peertransAdminsOnly() async =>
      (await attachedDatabase.metadataDao.metaValue(
        prefPeertransAdminsOnlyKey,
      )) ==
      '1';

  Future<void> setPeertransAdminsOnly(bool enabled) => attachedDatabase
      .metadataDao
      .setMetaValue(prefPeertransAdminsOnlyKey, enabled ? '1' : '0');
}
