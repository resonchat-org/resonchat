// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:matrix/matrix.dart' as mx;

/// A safe description of the failed step. SDK exceptions can contain tokens.
enum MatrixLoginFailure {
  discovery,
  insecure,
  unsupported,
  unreachable,
  login,
  rejected,
  limited,
  wrongAccount,
  device,
  session,
  sync;

  MatrixLoginException classify(Object error, StackTrace stack) {
    final failure = switch (error) {
      MatrixLoginFailure e => e,
      mx.BadServerLoginTypesException() => unsupported,
      http.ClientException() || TimeoutException() => unreachable,
      mx.MatrixException(error: mx.MatrixError.M_LIMIT_EXCEEDED) => limited,
      mx.MatrixException(
        error: mx.MatrixError.M_FORBIDDEN || mx.MatrixError.M_UNAUTHORIZED,
      )
          when this == login =>
        rejected,
      _ => this,
    };
    // Never forward raw HTTP bodies, exception text or credentials to the UI.
    final code =
        error is mx.MatrixException &&
            RegExp(r'^M_[A-Z0-9_]{1,64}$').hasMatch(error.errcode)
        ? error.errcode
        : null;
    Logger('MatrixLogin').warning(
      'Step $name failed (${code ?? error.runtimeType}): ${failure.name}',
      null,
      stack,
    );
    return MatrixLoginException(failure, code);
  }
}

class MatrixLoginException implements Exception {
  const MatrixLoginException(this.failure, [this.code]);
  final MatrixLoginFailure failure;
  final String? code;
}
