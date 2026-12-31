// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:logging/logging.dart';

import 'package:resonchat/logging/log_line.dart';

/// Capture library diagnostics for one probe and restore logging on teardown.
Future<void> Function() listenForDiagnostics({
  Level minimum = Level.WARNING,
  void Function(LogRecord)? inspect,
}) {
  final previous = Logger.root.level;
  Logger.root.level = inspect == null ? minimum : Level.FINEST;
  final subscription = Logger.root.onRecord.listen((record) {
    inspect?.call(record);
    if (record.level >= minimum) {
      stderr.writeln(formatLogRecord(record, redact: true));
    }
  });
  return () {
    Logger.root.level = previous;
    return subscription.cancel();
  };
}
