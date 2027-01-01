// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:resonchat/translate/local_models.dart';

class FakeModelStore implements LocalModelStore {
  final models = <TranslationModel>{};
  int installs = 0;
  int verifications = 0;
  Completer<void>? gate;

  @override
  Future<bool> installed(TranslationModel model) async =>
      models.contains(model);

  @override
  Future<String> verifiedDirectory(TranslationModel model) async {
    verifications++;
    if (!models.contains(model)) {
      throw LocalModelException(LocalModelError.missing, model);
    }
    return '/test/${model.id}';
  }

  @override
  Future<void> install(
    TranslationModel model,
    void Function(int) onBytes,
  ) async {
    installs++;
    onBytes(model.bytes ~/ 2);
    await gate?.future;
    models.add(model);
    onBytes(model.bytes);
  }

  @override
  void cancel(TranslationModel model) => gate?.completeError(
    LocalModelException(LocalModelError.cancelled, model),
  );

  @override
  Future<void> delete(TranslationModel model) async => models.remove(model);
}

class FakeModelRuntime implements LocalModelRuntime {
  String? detected = 'zh-Hans';
  String output = 'hello';
  int detections = 0;
  int releases = 0;
  final loaded = <TranslationModel>[];
  final routes = <List<TranslationModel>>[];
  Completer<void>? translating;

  @override
  Future<String?> detect(String text) async {
    detections++;
    return detected;
  }

  @override
  Future<void> load(TranslationModel model, String directory) async =>
      loaded.add(model);

  @override
  Future<String> translate(String text, List<TranslationModel> route) async {
    routes.add(route);
    await translating?.future;
    return output;
  }

  @override
  Future<void> release() async {
    loaded.clear();
    releases++;
  }
}
