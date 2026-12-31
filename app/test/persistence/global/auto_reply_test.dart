// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/persistence/global/auto_reply.dart';
import 'package:resonchat/persistence/global/global_database.dart';

void main() {
  late GlobalDatabase db;
  setUp(() => db = GlobalDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test(
    'saving and loading preserves the order and contents of rules',
    () async {
      const config = AutoReplyConfig(
        enabled: true,
        rules: [
          AutoReplyRule(id: 'b', pattern: 'hello', reply: 'Hi'),
          AutoReplyRule(id: 'a', pattern: '.+', reply: 'Away'),
        ],
      );
      await saveAutoReply(config, prefs: db);
      expect((await loadAutoReply(db)).toJson(), config.toJson());
    },
  );

  test('invalid settings never enable replies and a damaged rule does not hide valid rules', () async {
    for (final value in ['', '{', '[]', '{"enabled":"true"}']) {
      await db.preferencesDao.setString(autoReplyPrefKey, value);
      expect((await loadAutoReply(db)).enabled, isFalse);
    }
    await db.preferencesDao.setString(
      autoReplyPrefKey,
      '{"rules":[null,{},{"id":"1","pattern":"ok","reply":"yes"}]}',
    );
    expect((await loadAutoReply(db)).rules.single.id, '1');
  });
}
