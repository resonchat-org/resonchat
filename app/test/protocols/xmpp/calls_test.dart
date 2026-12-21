// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/protocols/xmpp/calls.dart';

void main() {
  test(
    'Jingle preserves termination reasons and distinguishes cancellation',
    () {
      for (final reason in [
        CallEndReason.rejected,
        CallEndReason.busy,
        CallEndReason.network,
        CallEndReason.timeout,
        CallEndReason.identity,
      ]) {
        expect(
          jingleEndReason(jingleTermination(reason, connected: false)),
          reason,
        );
      }
      expect(
        jingleTermination(CallEndReason.normal, connected: false),
        'cancel',
      );
      expect(
        jingleTermination(CallEndReason.normal, connected: true),
        'success',
      );
    },
  );

  test('Jingle simultaneous proposals converge even with an ID collision', () {
    for (final id in ['1', '2', '3']) {
      expect(winsProposal(id, 'a', '2', 'b'), !winsProposal('2', 'b', id, 'a'));
    }
  });
}
