// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:resonchat/translate/local_model_engine.dart';
import 'package:resonchat/translate/local_model_store_io.dart';
import 'package:resonchat/translate/marian_runtime.dart';
import 'package:resonchat/translate/offline_translator_engine.dart';

// This FFI-only plugin uses libc functions introduced in Android 9.
Future<bool> _supported() async {
  if (!Platform.isAndroid) return true;
  try {
    return await offlineTranslatorChannel.invokeMethod<bool>(
          'supportsLocalModels',
        ) ??
        false;
  } catch (_) {
    return false;
  }
}

final LocalModelEngine? localModelEngine =
    Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isLinux ||
        Platform.isWindows ||
        Platform.isMacOS
    ? LocalModelEngine(
        store: NativeModelStore(),
        runtime: MarianRuntime(),
        checkSupport: _supported,
      )
    : null;
