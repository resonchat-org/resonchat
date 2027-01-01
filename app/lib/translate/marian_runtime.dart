// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:mariannmt_wrapper/mariannmt_wrapper.dart';
import 'package:path/path.dart' as p;

import 'package:resonchat/translate/local_models.dart';

class MarianRuntime implements LocalModelRuntime {
  @override
  Future<String?> detect(String text) async {
    final result = await MarianTranslator.detectLanguageAsync(text);
    return result.isReliable ? result.language : null;
  }

  @override
  Future<void> load(TranslationModel model, String directory) async {
    String path(String prefix) => p.join(
      directory,
      model.files.singleWhere((f) => f.name.startsWith(prefix)).name,
    );

    // JSON is a YAML subset and escapes spaces, quotes and Windows paths.
    final shared = model.files.any((f) => f.name.startsWith('vocab.'));
    final config = jsonEncode({
      'models': [path('model.')],
      'vocabs': [
        path(shared ? 'vocab.' : 'srcvocab.'),
        path(shared ? 'vocab.' : 'trgvocab.'),
      ],
      'shortlist': [path('lex.'), 'false'],
      'beam-size': 1,
      'cpu-threads': 1,
      'quiet': true,
      'quiet-translation': true,
      'gemm-precision': 'int8shiftAlphaAll',
      'max-length-break': 128,
      'mini-batch-words': 1024,
      'workspace': 128,
    });
    // loadModel also initializes the native service if needed.
    await MarianTranslator.loadModelAsync(config, model.id);
  }

  @override
  Future<String> translate(String text, List<TranslationModel> route) async {
    final output = route.length == 1
        ? await MarianTranslator.translateMultipleAsync([text], route.single.id)
        : await MarianTranslator.pivotMultipleAsync(
            [text],
            route.first.id,
            route.last.id,
          );
    return output.single;
  }

  @override
  // Reset models and worker, not the process-wide logger. Resetting the
  // service in 1.0.4 leaves it registered and the next load fails.
  Future<void> release() => MarianTranslator.cleanupAsync(false);
}
