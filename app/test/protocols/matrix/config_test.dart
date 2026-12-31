// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';

void main() {
  test('Matrix login persists its server and exact ID without a password', () {
    final config = MatrixConfig.login('@Case:example.org:8448', 'secret');
    final account = StoredAccount(id: 'm1', config: config);
    final json = account.toJson();
    expect(json.containsKey('password'), isFalse);
    expect(config.serverOverride, isNull);
    final manual = MatrixConfig.login(
      '@alice:example.org',
      'secret',
      host: 'matrix.example.org',
    );
    expect(
      MatrixConfig.fromJson(manual.toJson()).serverOverride,
      Uri.https('matrix.example.org'),
    );
    final restored = StoredAccount.fromJson(json);
    expect(restored.identity, (ProtocolId.matrix, '@Case:example.org:8448'));
    expect(
      (restored.config as MatrixConfig).server,
      Uri.parse('https://example.org:8448'),
    );
    expect(
      () => MatrixConfig.login('invalid', 'secret'),
      throwsFormatException,
    );
    expect(
      () => MatrixConfig.login(
        '@a:example.org',
        'secret',
        host: 'http://example.org',
      ),
      throwsFormatException,
    );
  });
}
