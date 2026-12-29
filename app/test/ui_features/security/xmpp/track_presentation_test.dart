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
      expect(Track.pqOmemo.label, 'PQ');
      expect(Track.omemo.label, 'OM');
      expect(Track.none.label, 'NO');
      expect(
        {Track.pqOmemo.label, Track.omemo.label, Track.none.label}.length,
        3,
      );
    });

    test('each track has its own icon', () {
      expect(Track.pqOmemo.icon, isNot(Track.omemo.icon));
      expect(Track.pqOmemo.icon, isNot(Track.none.icon));
      expect(Track.omemo.icon, isNot(Track.none.icon));
    });

    test('each track explains itself without jargon alone', () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      for (final track in Track.values) {
        expect(track.localizedDescription(l10n), isNotEmpty);
      }
      expect(Track.pqOmemo.localizedDescription(l10n), contains('monocles'));
      expect(Track.omemo.localizedDescription(l10n), contains('OMEMO'));
    });
  });
}
