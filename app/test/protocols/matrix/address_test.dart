// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/matrix/address.dart';

void main() {
  test('account QR round trips and room links preserve case and sigils', () {
    const id = '@alice/test:example.org';
    expect(matrixScanAddress(matrixShareUri(id)), id);
    expect(
      matrixScanAddress('matrix:u/alice:example.org'),
      '@alice:example.org',
    );
    expect(
      matrixScanAddress('https://matrix.to/#/#Room:example.org'),
      '#Room:example.org',
    );
    expect(matrixScanAddress('!Opaque'), '!Opaque');
    expect(
      matrixScanAddress('https://example.org/#/@alice:example.org'),
      isNull,
    );
    expect(matrixScanAddress('alice@example.org'), isNull);
  });
}
