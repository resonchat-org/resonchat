// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import '../../tool/interop_diagnostics.dart';

void main() {
  test(
    'diagnostics restore the logging level and release the listener',
    () async {
      final previous = Logger.root.level;
      final received = <String>[];
      final stop = listenForDiagnostics(
        inspect: (r) => received.add(r.message),
      );
      try {
        Logger('sample').finest('wire');
      } finally {
        await stop();
      }
      Logger('sample').info('after teardown');
      expect(received, ['wire']);
      expect(Logger.root.level, previous);
    },
  );
}
