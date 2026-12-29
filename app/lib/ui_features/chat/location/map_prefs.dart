// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Location preview preferences (monocles): show maps preview toggle and a
// custom raster tile server template. Defaults to OpenStreetMap tiles.

import 'package:flutter/foundation.dart';

import 'package:resonchat/persistence/prefs_database.dart';

const String kDefaultMapTileTemplate =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const String prefMapPreviewsKey = 'pref_map_previews';
const String prefMapTileUrlKey = 'pref_map_tile_url';

@immutable
class MapPreviewSettings {
  const MapPreviewSettings({
    this.enabled = true,
    this.tileTemplate = kDefaultMapTileTemplate,
  });

  final bool enabled;
  final String tileTemplate;

  static bool isValidTemplate(String raw) {
    final trimmed = raw.trim();
    if (!(trimmed.startsWith('https://') || trimmed.startsWith('http://'))) {
      return false;
    }
    return trimmed.contains('{z}') &&
        trimmed.contains('{x}') &&
        trimmed.contains('{y}');
  }

  static MapPreviewSettings fromStored({
    String? enabledRaw,
    String? templateRaw,
  }) {
    final enabled = enabledRaw != '0';
    final template = templateRaw?.trim() ?? '';
    return MapPreviewSettings(
      enabled: enabled,
      tileTemplate: isValidTemplate(template)
          ? template
          : kDefaultMapTileTemplate,
    );
  }

  String urlFor(int z, int x, int y) => tileTemplate
      .replaceAll('{z}', '$z')
      .replaceAll('{x}', '$x')
      .replaceAll('{y}', '$y');

  @override
  bool operator ==(Object other) =>
      other is MapPreviewSettings &&
      other.enabled == enabled &&
      other.tileTemplate == tileTemplate;

  @override
  int get hashCode => Object.hash(enabled, tileTemplate);
}

final ValueNotifier<MapPreviewSettings> mapPreviewSettings =
    ValueNotifier<MapPreviewSettings>(const MapPreviewSettings());

Future<MapPreviewSettings> loadMapPreviewSettings([
  PrefsDatabase? prefs,
]) async {
  try {
    final db = prefs ?? appPrefs;
    return MapPreviewSettings.fromStored(
      enabledRaw: await db.getString(prefMapPreviewsKey),
      templateRaw: await db.getString(prefMapTileUrlKey),
    );
  } catch (_) {
    return const MapPreviewSettings();
  }
}

Future<void> refreshMapPreviewSettings([PrefsDatabase? prefs]) async {
  mapPreviewSettings.value = await loadMapPreviewSettings(prefs);
}

Future<void> saveMapPreviewSettings(
  MapPreviewSettings value, {
  PrefsDatabase? prefs,
}) async {
  final db = prefs ?? appPrefs;
  final normalized = MapPreviewSettings(
    enabled: value.enabled,
    tileTemplate: MapPreviewSettings.isValidTemplate(value.tileTemplate)
        ? value.tileTemplate.trim()
        : kDefaultMapTileTemplate,
  );
  await db.transaction(() async {
    await db.setString(prefMapPreviewsKey, normalized.enabled ? '1' : '0');
    await db.setString(prefMapTileUrlKey, normalized.tileTemplate);
  });
  mapPreviewSettings.value = normalized;
}
