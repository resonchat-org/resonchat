// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/ui_features/security/xmpp/security_viewmodel.dart';

void main() {
  const alice = PeerFingerprintRow(
    peerJid: 'alice@example.org',
    deviceId: 1,
    fingerprint: 'aa',
    omemo2: false,
    trust: FingerprintTrust.undecided,
  );
  const bob = PeerFingerprintRow(
    peerJid: 'bob@example.org',
    deviceId: 2,
    fingerprint: 'bb',
    omemo2: true,
    trust: FingerprintTrust.blind,
  );

  test('a single member refresh keeps other members’ changes pending', () {
    final committed = {alice.identity: alice.trust, bob.identity: bob.trust};
    final rows = mergeFingerprintRows(
      [bob],
      current: [
        alice.copyWith(trust: FingerprintTrust.verified),
        bob.copyWith(trust: FingerprintTrust.untrusted),
      ],
      committed: committed,
      refreshedOwners: {bob.peerJid},
    );
    expect(rows.map((row) => row.trust), [
      FingerprintTrust.verified,
      FingerprintTrust.untrusted,
    ]);
    expect(committed[alice.identity], FingerprintTrust.undecided);
    expect(committed[bob.identity], FingerprintTrust.blind);
  });

  test('a concurrent trust update invalidates an older staged choice', () {
    final committed = {bob.identity: bob.trust};
    final rows = mergeFingerprintRows(
      [bob.copyWith(trust: FingerprintTrust.untrusted)],
      current: [bob.copyWith(trust: FingerprintTrust.verified)],
      committed: committed,
    );
    expect(rows.single.trust, FingerprintTrust.untrusted);
    expect(committed[bob.identity], FingerprintTrust.untrusted);
  });
}
