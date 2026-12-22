// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/ui_features/security/xmpp/track_presentation.dart';

void main() {
  group('labels', () {
    test('each track has a distinct two-letter code', () {
      expect(Track.pq.label, 'O2');
      expect(Track.standard.label, 'OM');
      expect(Track.none.label, 'NO');
      expect(
        {Track.pq.label, Track.standard.label, Track.none.label}.length,
        3,
      );
    });

    test('each track has its own icon', () {
      expect(Track.pq.icon, isNot(Track.standard.icon));
      expect(Track.pq.icon, isNot(Track.none.icon));
      expect(Track.standard.icon, isNot(Track.none.icon));
    });

    test('each track explains itself without jargon alone', () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      for (final track in Track.values) {
        expect(track.localizedDescription(l10n), isNotEmpty);
      }
      expect(Track.pq.localizedDescription(l10n), contains('monocles'));
      expect(Track.standard.localizedDescription(l10n), contains('OMEMO'));
    });
  });
}
