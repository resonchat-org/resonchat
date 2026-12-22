// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Static location bubble preview, drawn on device from public map tiles
// (monocles-style OSM tile preview). No map SDK: 3×2 raster tiles around the
// point plus a pin, cached in memory, with a graceful offline fallback.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/chat/map_prefs.dart';

const double kLocationPreviewWidth = 236;
const double kLocationPreviewHeight = 148;
const int _tilePx = 256;
const int _maxCachedTiles = 96;

final Map<String, Uint8List> _tileCache = {};

Future<Uint8List?> _fetchTile(String url) async {
  final cached = _tileCache[url];
  if (cached != null) return cached;
  try {
    final response = await http
        .get(Uri.parse(url), headers: {'User-Agent': 'ResonChat/0.0.6'})
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
    if (_tileCache.length >= _maxCachedTiles) {
      _tileCache.remove(_tileCache.keys.first);
    }
    _tileCache[url] = response.bodyBytes;
    return response.bodyBytes;
  } catch (_) {
    return null;
  }
}

class LocationPreview extends StatefulWidget {
  const LocationPreview({
    super.key,
    required this.point,
    required this.allowTiles,
    this.tileLoader,
    this.onOpen,
  });

  final GeoPoint point;
  final Future<bool> Function() allowTiles;

  /// Tests inject deterministic tile bytes; production uses [_fetchTile].
  final Future<Uint8List?> Function(String url)? tileLoader;

  /// Tests inject a tap handler; production opens OpenStreetMap externally.
  final VoidCallback? onOpen;

  @override
  State<LocationPreview> createState() => _LocationPreviewState();
}

class _LocationPreviewState extends State<LocationPreview> {
  final Map<(int, int), Uint8List> _tiles = {};
  bool _loading = true;
  int _generation = 0;

  int get _zoom => widget.point.zoom ?? 15;

  @override
  void initState() {
    super.initState();
    mapPreviewSettings.addListener(_onSettingsChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    mapPreviewSettings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    _tiles.clear();
    _loading = true;
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant LocationPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.point != widget.point) {
      _tiles.clear();
      _loading = true;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final settings = mapPreviewSettings.value;
    final allowed = settings.enabled && await widget.allowTiles();
    if (!mounted || generation != _generation) return;
    if (!allowed) {
      setState(() => _loading = false);
      return;
    }
    final z = _zoom;
    final n = 1 << z;
    final latRad = widget.point.latitude * math.pi / 180;
    final xd = (widget.point.longitude + 180) / 360 * n;
    final yd =
        (1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) /
        2 *
        n;
    final baseX = xd.floor() - 1;
    final baseY = yd.floor() - 1;
    final loader = widget.tileLoader ?? _fetchTile;
    final futures = <Future<void>>[];
    for (var dx = 0; dx < 3; dx++) {
      for (var dy = 0; dy < 2; dy++) {
        final tx = (baseX + dx) % n;
        final ty = (baseY + dy).clamp(0, n - 1);
        final key = (tx, ty);
        if (_tiles.containsKey(key)) continue;
        futures.add(
          loader(settings.urlFor(z, tx, ty)).then((bytes) {
            if (bytes != null && mounted && generation == _generation) {
              setState(() => _tiles[key] = bytes);
            }
          }),
        );
      }
    }
    await Future.wait(futures);
    if (mounted && generation == _generation) setState(() => _loading = false);
  }

  Future<void> _open() async {
    final custom = widget.onOpen;
    if (custom != null) {
      custom();
      return;
    }
    try {
      await launchUrl(
        Uri.parse(widget.point.osmUrl),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final z = _zoom;
    final n = 1 << z;
    final latRad = widget.point.latitude * math.pi / 180;
    final xd = (widget.point.longitude + 180) / 360 * n;
    final yd =
        (1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) /
        2 *
        n;
    final baseX = xd.floor() - 1;
    final baseY = yd.floor() - 1;
    final mapLeft = kLocationPreviewWidth / 2 - (xd - baseX) * _tilePx;
    final mapTop = kLocationPreviewHeight / 2 - (yd - baseY) * _tilePx;
    final hasTiles = _tiles.isNotEmpty;

    return Semantics(
      button: true,
      label: context.l10n.locationPreviewLabel(widget.point.label),
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => unawaited(_open()),
          child: SizedBox(
            width: kLocationPreviewWidth,
            height: kLocationPreviewHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (hasTiles)
                  ClipRect(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (var dx = 0; dx < 3; dx++)
                          for (var dy = 0; dy < 2; dy++)
                            Builder(
                              builder: (context) {
                                final tx = (baseX + dx) % n;
                                final ty = (baseY + dy).clamp(0, n - 1);
                                final bytes = _tiles[(tx, ty)];
                                if (bytes == null) return const SizedBox();
                                return Positioned(
                                  left: mapLeft + dx * _tilePx,
                                  top: mapTop + dy * _tilePx,
                                  width: _tilePx.toDouble(),
                                  height: _tilePx.toDouble(),
                                  child: Image.memory(
                                    bytes,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                  ),
                                );
                              },
                            ),
                      ],
                    ),
                  )
                else
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          scheme.primaryContainer,
                          scheme.secondaryContainer,
                        ],
                      ),
                    ),
                    child: Center(
                      child: _loading
                          ? SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.onPrimaryContainer,
                              ),
                            )
                          : Icon(
                              Icons.map_outlined,
                              size: 38,
                              color: scheme.onPrimaryContainer.withValues(
                                alpha: 0.7,
                              ),
                            ),
                    ),
                  ),
                // Pin sits exactly over the point; the tiles are positioned so
                // the geographic coordinate is the widget centre.
                Center(
                  child: Icon(
                    Icons.location_pin,
                    size: 34,
                    color: scheme.error,
                    shadows: const [
                      Shadow(color: Colors.black38, blurRadius: 4),
                    ],
                  ),
                ),
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surface.withValues(alpha: 0.86),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      child: Text(
                        widget.point.label,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
                if (hasTiles)
                  Positioned(
                    right: 5,
                    bottom: 5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surface.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 1,
                        ),
                        child: Text(
                          '© OpenStreetMap',
                          style: TextStyle(
                            fontSize: 8,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
