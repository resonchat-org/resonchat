// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Location preview preferences (monocles): show maps preview toggle and a
// custom raster tile server template. Defaults to OpenStreetMap tiles.

import 'package:flutter/foundation.dart';

import 'package:resonchat/persistence/global/global_database.dart';

const String kDefaultMapTileTemplate =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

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
  GlobalDatabase? prefs,
]) async {
  try {
    final db = prefs ?? globalDatabase;
    final saved = await db.preferencesDao.mapPreview();
    return MapPreviewSettings.fromStored(
      enabledRaw: saved.enabled,
      templateRaw: saved.template,
    );
  } catch (_) {
    return const MapPreviewSettings(enabled: false);
  }
}

Future<void> refreshMapPreviewSettings([GlobalDatabase? prefs]) async {
  mapPreviewSettings.value = await loadMapPreviewSettings(prefs);
}

Future<void> saveMapPreviewSettings(
  MapPreviewSettings value, {
  GlobalDatabase? prefs,
}) async {
  final db = prefs ?? globalDatabase;
  final normalized = MapPreviewSettings(
    enabled: value.enabled,
    tileTemplate: MapPreviewSettings.isValidTemplate(value.tileTemplate)
        ? value.tileTemplate.trim()
        : kDefaultMapTileTemplate,
  );
  await db.preferencesDao.setMapPreview(
    normalized.enabled,
    normalized.tileTemplate,
  );
  mapPreviewSettings.value = normalized;
}
