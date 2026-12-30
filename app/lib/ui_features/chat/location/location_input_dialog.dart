// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';

/// Manual coordinate entry for a static `geo:` location message. Kept simple
/// and permission-free: no GPS plugin, works identically on desktop and web.
class LocationInputDialog extends StatefulWidget {
  const LocationInputDialog({super.key});

  @override
  State<LocationInputDialog> createState() => _CoordinateInputState();
}

class _CoordinateInputState extends State<LocationInputDialog> {
  final _lat = TextEditingController();
  final _lon = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  void _submit() {
    final lat = double.tryParse(_lat.text.trim().replaceAll(',', '.'));
    final lon = double.tryParse(_lon.text.trim().replaceAll(',', '.'));
    if (lat == null ||
        lon == null ||
        lat < -90 ||
        lat > 90 ||
        lon < -180 ||
        lon > 180) {
      setState(() => _error = context.l10n.locationInvalid);
      return;
    }
    Navigator.pop(context, GeoPoint(latitude: lat, longitude: lon, zoom: 15));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AdaptiveDialog(
      title: Text(l10n.shareLocationTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _lat,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: InputDecoration(
              labelText: l10n.latitude,
              hintText: '35.6762',
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _lon,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: InputDecoration(
              labelText: l10n.longitude,
              hintText: '139.6503',
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.sendAction)),
      ],
    );
  }
}
