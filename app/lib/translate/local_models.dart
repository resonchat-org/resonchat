// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/translate/chat_auto_translate.dart';

class ModelFile {
  const ModelFile({
    required this.name,
    required this.url,
    required this.bytes,
    required this.sha256,
  });

  final String name;
  final String url;
  final int bytes;
  final String sha256;
}

class TranslationModel {
  const TranslationModel({
    required this.from,
    required this.to,
    required this.version,
    required this.files,
  });

  final String from;
  final String to;
  final String version;
  final List<ModelFile> files;

  String get id => '$from-$to';
  int get bytes => files.fold(0, (total, file) => total + file.bytes);
  String get label =>
      '${translateLanguageLabel(from)} → ${translateLanguageLabel(to)}';
}

enum LocalModelError {
  unsupported,
  unknownLanguage,
  missing,
  corrupt,
  download,
  cancelled,
  inference,
}

class LocalModelException implements Exception {
  const LocalModelException(this.error, [this.model]);

  final LocalModelError error;
  final TranslationModel? model;
}

abstract interface class LocalModelStore {
  Future<bool> installed(TranslationModel model);
  Future<String> verifiedDirectory(TranslationModel model);
  Future<void> install(TranslationModel model, void Function(int) onBytes);
  void cancel(TranslationModel model);
  Future<void> delete(TranslationModel model);
}

/// Native inference has no network or file-management responsibilities.
abstract interface class LocalModelRuntime {
  Future<String?> detect(String text);
  Future<void> load(TranslationModel model, String directory);
  Future<String> translate(String text, List<TranslationModel> route);
  Future<void> release();
}
