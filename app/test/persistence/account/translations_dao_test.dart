// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/translate/translation_prefs.dart';

void main() {
  const chat = 'alice@example.test';
  const revision = '6c5d1ad1-e7d6-4c98-a060-908763f446bd';
  late AccountDatabase db;
  late TranslationsDao dao;
  setUp(() {
    db = AccountDatabase(NativeDatabase.memory());
    dao = db.translationsDao;
    addTearDown(db.close);
  });

  Future<void> expectAsk(String id) async {
    final choice = await dao.chatTranslationChoice(id);
    expect(choice.isHidden, isFalse);
    expect(choice.enabledRevision, isNull);
  }

  test(
    'legacy targets and malformed metadata never authorize translation',
    () async {
      await db
          .into(db.chatTranslateSettings)
          .insert(
            ChatTranslateSettingsCompanion.insert(chatJid: chat, lang: 'en'),
          );
      await expectAsk(chat);
      await dao.setChatTranslationChoice(
        chat,
        const ChatTranslationChoice.enabled(revision),
      );
      const key = 'chat_translation:$chat';
      expect(await db.metadataDao.metaValue(key), revision);
      await db.metadataDao.setMetaValue(key, 'invalid');
      await expectAsk(chat);
      final legacy = TranslationPrefs.defaults.revision;
      await dao.setChatTranslationChoice(
        chat,
        ChatTranslationChoice.enabled(legacy),
      );
      expect((await dao.chatTranslationChoice(chat)).enabledRevision, legacy);
      await dao.setChatTranslationChoice(
        chat,
        const ChatTranslationChoice.hidden(),
      );
      final hidden = await dao.chatTranslationChoice(chat);
      expect(hidden.isHidden, isTrue);
      expect(hidden.enabledRevision, isNull);
      await dao.setChatTranslationChoice(
        chat,
        const ChatTranslationChoice.ask(),
      );
      expect(await db.metadataDao.metaValue(key), isNull);
      await expectAsk(chat);
      expect(
        (await db.select(db.chatTranslateSettings).getSingle()).lang,
        'en',
      );
    },
  );

  test(
    'XMPP deletion and Matrix forgetting clear only the affected choice',
    () async {
      final matrix = MatrixDatabase('test', DriftMatrixStore(db));
      const room = mx.RoomId('!room:test');
      await db.conversationsDao.upsertChat(chat);
      await dao.setChatTranslationChoice(
        chat,
        const ChatTranslationChoice.enabled(revision),
      );
      await dao.setChatTranslationChoice(
        room,
        const ChatTranslationChoice.hidden(),
      );
      expect((await dao.chatTranslationChoice(chat)).enabledRevision, revision);
      await db.conversationsDao.deleteChat(chat);
      await expectAsk(chat);
      expect((await dao.chatTranslationChoice(room)).isHidden, isTrue);
      await matrix.forgetRoom(room);
      await expectAsk(room);
    },
  );
}
