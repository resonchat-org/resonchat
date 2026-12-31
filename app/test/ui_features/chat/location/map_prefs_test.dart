// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_features/chat/location/map_prefs.dart';

void main() {
  test('failed server change rolls back the map preview switch', () async {
    final db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.preferencesDao.setString(prefMapPreviewsKey, '0');
    await db.customStatement("""
      CREATE TRIGGER reject_tile BEFORE INSERT ON prefs
      WHEN NEW.key = '$prefMapTileUrlKey'
      BEGIN SELECT RAISE(ABORT, 'write failed'); END
    """);
    await expectLater(
      saveMapPreviewSettings(const MapPreviewSettings(), prefs: db),
      throwsA(anything),
    );
    expect((await loadMapPreviewSettings(db)).enabled, isFalse);
  });

  test('map preview settings validate templates and default safely', () {
    expect(MapPreviewSettings.isValidTemplate(kDefaultMapTileTemplate), isTrue);
    expect(
      MapPreviewSettings.isValidTemplate(
        'https://tiles.example/{z}/{x}/{y}.png',
      ),
      isTrue,
    );
    expect(
      MapPreviewSettings.isValidTemplate('https://tiles.example/{z}.png'),
      isFalse,
    );
    expect(
      MapPreviewSettings.isValidTemplate('ftp://example/{z}/{x}/{y}'),
      isFalse,
    );

    final fallback = MapPreviewSettings.fromStored(
      enabledRaw: '0',
      templateRaw: 'not a url',
    );
    expect(fallback.enabled, isFalse);
    expect(fallback.tileTemplate, kDefaultMapTileTemplate);

    final custom = MapPreviewSettings.fromStored(
      enabledRaw: null,
      templateRaw: 'https://tiles.example/{z}/{x}/{y}.png',
    );
    expect(custom.enabled, isTrue);
    expect(custom.urlFor(15, 3, 4), 'https://tiles.example/15/3/4.png');
  });
}
