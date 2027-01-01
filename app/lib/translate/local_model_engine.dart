// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:synchronized/synchronized.dart';

import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/local_models.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_models.dart';

/// A direction is installed independently. English is the pivot, never a
/// network fallback. The same route drives the picker and inference.
List<TranslationModel> modelRoute(String from, String to) {
  TranslationModel direction(String source, String target) =>
      translationModels.firstWhere(
        (m) => m.from == source && m.to == target,
        orElse: () =>
            throw const LocalModelException(LocalModelError.unsupported),
      );
  if (from == to) return const [];
  if (from == 'en' || to == 'en') return [direction(from, to)];
  return [direction(from, 'en'), direction('en', to)];
}

const _samples = {
  'en': 'Good morning! How are you today?',
  'zh': '早上好！你今天过得怎么样？',
  'ja': 'おはようございます。お元気ですか？',
  'ko': '좋은 아침입니다. 오늘은 어떠세요?',
  'es': 'Buenos días, ¿cómo estás?',
  'fr': 'Bonjour, comment allez-vous ?',
  'de': 'Guten Morgen, wie geht es Ihnen?',
  'pt': 'Bom dia, como você está?',
  'ru': 'Доброе утро! Как дела?',
  'ar': 'صباح الخير، كيف حالك؟',
  'it': 'Buongiorno, come stai?',
};

class LocalModelEngine extends ChangeNotifier implements TranslationEngine {
  LocalModelEngine({
    required this._store,
    required this._runtime,
    this._checkSupport,
  });

  final Future<bool> Function()? _checkSupport;
  late final Future<bool> supported =
      _checkSupport?.call() ?? Future.value(true);

  final LocalModelStore _store;
  final LocalModelRuntime _runtime;
  final _lock = Lock();
  final _loaded = <TranslationModel>{};
  final _installed = <TranslationModel>{};
  final _downloads = <TranslationModel, Future<void>>{};
  final _progress = <TranslationModel, int>{};
  final _deleting = <TranslationModel>{};
  Timer? _timer;
  bool _active = false;

  @override
  TranslationEngineId get id => TranslationEngineId.localModel;

  bool installed(TranslationModel model) => _installed.contains(model);
  int? progress(TranslationModel model) => _progress[model];
  bool deleting(TranslationModel model) => _deleting.contains(model);

  Future<void> refresh() async {
    for (final model in translationModels) {
      if (_progress.containsKey(model) || deleting(model)) continue;
      final present = await _store.installed(model);
      if (_progress.containsKey(model) || deleting(model)) continue;
      if (present) {
        _installed.add(model);
      } else {
        _installed.remove(model);
      }
    }
    notifyListeners();
  }

  Future<void> download(TranslationModel model) {
    if (deleting(model) || installed(model)) return Future.value();
    return _downloads.putIfAbsent(model, () => _install(model));
  }

  Future<void> _install(TranslationModel model) async {
    _progress[model] = 0;
    notifyListeners();
    try {
      await _store.install(model, (bytes) {
        // Rebuild progress only when the displayed percentage changes.
        if (bytes * 100 ~/ model.bytes ==
            _progress[model]! * 100 ~/ model.bytes) {
          return;
        }
        _progress[model] = bytes;
        notifyListeners();
      });
      _installed.add(model);
    } finally {
      _downloads.remove(model);
      _progress.remove(model);
      notifyListeners();
    }
  }

  void cancel(TranslationModel model) => _store.cancel(model);

  Future<void> delete(TranslationModel model) async {
    if (_progress.containsKey(model) || !_deleting.add(model)) return;
    notifyListeners();
    try {
      await _lock.synchronized(() async {
        if (_loaded.contains(model)) await _release();
        await _store.delete(model);
        _installed.remove(model);
      });
    } finally {
      _deleting.remove(model);
      notifyListeners();
    }
  }

  Future<void> _release() async {
    _timer?.cancel();
    if (!_active) return;
    _active = false;
    _loaded.clear();
    await _runtime.release();
  }

  Future<void> release() => _lock.synchronized(_release);

  @override
  Future<TranslationResult> translate({
    required String text,
    required String targetLang,
    String sourceLang = 'auto',
  }) => _lock.synchronized(() async {
    _timer?.cancel();
    try {
      if (text.trim().isEmpty || text.contains('\u0000')) {
        throw const LocalModelException(LocalModelError.inference);
      }
      final target = languageTag(targetLang);
      if (!_samples.containsKey(target) || !await supported) {
        throw const LocalModelException(LocalModelError.unsupported);
      }
      var source = languageTag(sourceLang);
      if (sourceLang == 'auto') {
        _active = true;
        source = languageTag(await _runtime.detect(text));
      }
      if (source == null || source == 'un') {
        throw const LocalModelException(LocalModelError.unknownLanguage);
      }
      if (source == target) {
        return TranslationResult(text: text, detectedSource: source);
      }
      final route = modelRoute(source, target!);
      // The native service owns a process-wide cache without per-model eviction.
      if (_loaded.any((m) => !route.contains(m))) await _release();
      for (final model in route) {
        if (_loaded.contains(model)) continue;
        if (_progress.containsKey(model) || deleting(model)) {
          throw LocalModelException(LocalModelError.missing, model);
        }
        final directory = await _store.verifiedDirectory(model);
        _active = true;
        await _runtime.load(model, directory);
        _loaded.add(model);
      }
      final translated = await _runtime.translate(text, route);
      if (translated.trim().isEmpty) {
        throw const LocalModelException(LocalModelError.inference);
      }
      return TranslationResult(text: translated, detectedSource: source);
    } on LocalModelException catch (e) {
      if (e.error == LocalModelError.corrupt ||
          e.error == LocalModelError.missing) {
        if (_installed.remove(e.model)) notifyListeners();
      }
      rethrow;
    } catch (_) {
      await _release();
      throw const LocalModelException(LocalModelError.inference);
    } finally {
      if (_active) {
        _timer = Timer(const Duration(minutes: 5), () => unawaited(release()));
      }
    }
  });

  Future<void> testRoute(String source, String target) async {
    await translate(
      text: _samples[source]!,
      sourceLang: source,
      targetLang: target,
    );
  }

  @override
  Future<void> testConnection({required String targetLang}) =>
      testRoute(targetLang == 'en' ? 'zh' : 'en', targetLang);
}
