// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/persistence/global/global_database.dart';

const _qualityKey = 'photo_quality';
const String prefMapPreviewsKey = 'pref_map_previews';
const String prefMapTileUrlKey = 'pref_map_tile_url';

extension MediaSettings on PreferencesDao {
  Future<String?> photoQuality() => getString(_qualityKey);
  Future<void> setPhotoQuality(String value) => setString(_qualityKey, value);
  Future<({String? enabled, String? template})> mapPreview() => transaction(
    () async => (
      enabled: await readSetting(
        prefMapPreviewsKey,
        decode: (value) => value,
        defaultValue: '1',
        strictDefaultValue: '0',
      ),
      template: await getString(prefMapTileUrlKey),
    ),
  );
  Future<void> setMapPreview(bool enabled, String template) =>
      transaction(() async {
        await setString(prefMapPreviewsKey, enabled ? '1' : '0');
        await setString(prefMapTileUrlKey, template);
      });
}
