// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/matrix/address.dart';

void main() {
  test('channel addresses use the account domain, including its port', () {
    const server = 'example.org:8448';
    for (final input in ['News', '#News', '#News:$server']) {
      expect(localRoomAlias(input, server), '#News:$server');
    }
    for (final input in [
      '',
      '#',
      '#:example.org',
      'a b',
      '#x:other.org',
      '##x',
      '群' * 83,
    ]) {
      expect(localRoomAlias(input, server), isNull, reason: input);
    }
  });

  test('event links preserve case, event ID and routing hints', () {
    final link = parseMatrixLink(
      matrixEventLink('!Ab:example.org', r'$Event:example.org'),
    )!;
    expect(link.address, '!Ab:example.org');
    expect(link.event, r'$Event:example.org');
    final native = parseMatrixLink(
      'matrix:roomid/Ab:example.org/e/Event?via=a.org&via=b.org%3A8448',
    )!;
    expect(native.event, r'$Event');
    expect(native.via, ['a.org', 'b.org:8448']);
    expect(
      matrixScanAddress(matrixEventLink('!Ab:example.org', r'$Event')),
      isNull,
    );
  });

  test('reject ambiguous or invalid destinations', () {
    for (final uri in [
      'matrix:u/a:b.org/e/foo',
      'matrix:roomid/abc/e/foo/extra',
      'matrix:roomid/a?via=evil.org%2Fpath',
      'matrix:r/foo:server?action=delete',
      'matrix:u/%0a:example.org',
      'https://matrix.to.evil/#/@a:b.org',
      'matrix:r/%ZZ:example.org',
    ]) {
      expect(parseMatrixLink(uri), isNull, reason: uri);
    }
  });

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
