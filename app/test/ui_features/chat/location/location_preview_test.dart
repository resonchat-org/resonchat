// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/location/location_preview.dart';
import 'package:resonchat/ui_features/chat/location/map_prefs.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lYV7WQAAAABJRU5ErkJggg==',
);

Widget wrap(Widget child) => MaterialApp(
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  group('GeoPoint', () {
    test('parses geo URIs, optional zoom and rejects ordinary text', () {
      final p = GeoPoint.tryParse('geo:35.6762,139.6503?z=16');
      expect(p, isNotNull);
      expect(p!.latitude, 35.6762);
      expect(p.longitude, 139.6503);
      expect(p.zoom, 16);
      expect(p.toGeoUri(), 'geo:35.676200,139.650300?z=16');
      expect(p.osmUrl, contains('mlat=35.6762'));

      expect(GeoPoint.tryParse(' geo:1.5,-2.5;u=5 ')?.longitude, -2.5);
      expect(GeoPoint.tryParse('52.5, 13.4')?.latitude, 52.5);
      // Zoom is clamped into the OSM range.
      expect(GeoPoint.tryParse('geo:1,2?z=99')?.zoom, 19);
      expect(GeoPoint.tryParse('hello 1,2'), isNull);
      expect(GeoPoint.tryParse('geo:91,0'), isNull);
      expect(GeoPoint.tryParse('geo:0,181'), isNull);
      expect(GeoPoint.tryParse(''), isNull);
    });
  });

  testWidgets('renders cached tiles, pin, coordinates and opens on tap', (
    tester,
  ) async {
    var requested = <String>[];
    var opened = 0;
    await tester.pumpWidget(
      wrap(
        LocationPreview(
          allowTiles: () async => true,
          point: const GeoPoint(latitude: 35.6762, longitude: 139.6503),
          tileLoader: (url) async {
            requested.add(url);
            return Uint8List.fromList(_png);
          },
          onOpen: () => opened++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(requested, hasLength(6));
    expect(find.text('35.6762, 139.6503'), findsOneWidget);
    expect(find.text('© OpenStreetMap'), findsOneWidget);
    expect(find.byType(Image), findsNWidgets(6));
    expect(find.byIcon(Icons.location_pin), findsOneWidget);

    await tester.tap(find.byType(LocationPreview));
    expect(opened, 1);
  });

  testWidgets(
    'untrusted locations remain tappable without contacting the tile server',
    (tester) async {
      var requests = 0, opened = 0;
      await tester.pumpWidget(
        wrap(
          LocationPreview(
            point: const GeoPoint(latitude: 1, longitude: 2),
            allowTiles: () async => false,
            tileLoader: (_) async {
              requests++;
              return _png;
            },
            onOpen: () => opened++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, 0);
      await tester.tap(find.byType(LocationPreview));
      expect(opened, 1);
    },
  );

  testWidgets('disabled map previews skip tile requests', (tester) async {
    mapPreviewSettings.value = const MapPreviewSettings(enabled: false);
    addTearDown(() => mapPreviewSettings.value = const MapPreviewSettings());
    var requested = 0;
    await tester.pumpWidget(
      wrap(
        LocationPreview(
          allowTiles: () async => true,
          point: const GeoPoint(latitude: 1, longitude: 2),
          tileLoader: (_) async {
            requested++;
            return Uint8List.fromList(_png);
          },
          onOpen: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requested, 0);
    expect(find.byIcon(Icons.map_outlined), findsOneWidget);
    expect(find.byIcon(Icons.location_pin), findsOneWidget);
  });

  testWidgets('falls back to a map placeholder when tiles fail', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        LocationPreview(
          allowTiles: () async => true,
          point: const GeoPoint(latitude: -33.86, longitude: 151.2),
          tileLoader: (_) async => null,
          onOpen: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.map_outlined), findsOneWidget);
    expect(find.byIcon(Icons.location_pin), findsOneWidget);
    expect(find.text('-33.8600, 151.2000'), findsOneWidget);
  });
}
