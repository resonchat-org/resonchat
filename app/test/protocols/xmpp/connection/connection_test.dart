// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';

void main() {
  test(
    'disconnect cancels a connect still tearing down the old stream',
    () async {
      final service = XmppService();
      final login = service.connect(
        jid: 'user@example.invalid',
        password: 'test',
      );
      await service.disconnect();

      expect(await login, isFalse);
      expect(service.state, ConnectionStatus.disconnected);
      expect(service.pubsub, isNull);
      expect(service.lastFailure, isNull);
    },
  );
}
