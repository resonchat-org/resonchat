// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Location messages: `geo:` URIs (RFC 5870) shared as normal message bodies,
// the way Conversations / monocles exchange static locations without adding a
// new XEP or a server-side feature.

/// A static geographic point from a `geo:` URI.
class GeoPoint {
  const GeoPoint({required this.latitude, required this.longitude, this.zoom});

  final double latitude;
  final double longitude;

  /// Optional zoom level from `;z=` / `?z=`, clamped 1..19.
  final int? zoom;

  bool get isValid =>
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180 &&
      latitude.isFinite &&
      longitude.isFinite;

  /// Parses `geo:lat,lon`, `geo:lat,lon;u=...`, `geo:lat,lon?z=15` or a bare
  /// `lat,lon` pair (trimmed). Returns null for anything else so ordinary chat
  /// text that merely mentions numbers is never turned into a map.
  static GeoPoint? tryParse(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    String? query;
    final q = text.indexOf('?');
    if (q >= 0) {
      query = text.substring(q + 1);
      text = text.substring(0, q).trim();
    }
    if (text.toLowerCase().startsWith('geo:')) {
      text = text.substring(4);
    } else if (!RegExp(r'^-?\d+(\.\d+)?$')
        .hasMatch(text.split(',').first.trim())) {
      return null;
    }
    final semi = text.indexOf(';');
    if (semi >= 0) text = text.substring(0, semi);
    final parts = text.split(',');
    if (parts.length != 2) return null;
    final lat = double.tryParse(parts[0].trim());
    final lon = double.tryParse(parts[1].trim());
    if (lat == null || lon == null) return null;
    int? zoom;
    if (query != null) {
      for (final pair in query.split('&')) {
        final kv = pair.split('=');
        if (kv.length == 2 && kv[0].toLowerCase() == 'z') {
          zoom = int.tryParse(kv[1]);
        }
      }
    }
    final point = GeoPoint(
      latitude: lat,
      longitude: lon,
      zoom: zoom?.clamp(1, 19),
    );
    return point.isValid ? point : null;
  }

  /// Canonical wire body, six decimal places (~11 cm).
  String toGeoUri() {
    final lat = latitude.toStringAsFixed(6);
    final lon = longitude.toStringAsFixed(6);
    final z = zoom == null ? '' : '?z=$zoom';
    return 'geo:$lat,$lon$z';
  }

  /// Human-readable coordinate caption shown under the map.
  String get label =>
      '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}';

  String get osmUrl {
    final z = zoom ?? 15;
    return 'https://www.openstreetmap.org/?mlat=$latitude&mlon=$longitude'
        '#map=$z/$latitude/$longitude';
  }

  @override
  bool operator ==(Object other) =>
      other is GeoPoint &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.zoom == zoom;

  @override
  int get hashCode => Object.hash(latitude, longitude, zoom);
}
