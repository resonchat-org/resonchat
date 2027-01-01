// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/local_model_engine.dart';
import 'package:resonchat/translate/local_models.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_models.dart';

import 'local_model_fakes.dart';

void main() {
  late FakeModelStore store;
  late FakeModelRuntime runtime;
  late LocalModelEngine engine;
  final zhEn = modelRoute('zh', 'en').single;
  final enFr = modelRoute('en', 'fr').single;
  setUp(() {
    store = FakeModelStore();
    runtime = FakeModelRuntime();
    engine = LocalModelEngine(store: store, runtime: runtime);
    addTearDown(engine.release);
  });

  Matcher fails(LocalModelError error) => throwsA(
    isA<LocalModelException>().having((e) => e.error, 'reason', error),
  );

  test(
    'catalog covers all picker languages with pinned complete directions',
    () {
      for (final id in TranslationEngineId.values) {
        expect(TranslationEngineIdX.tryParse(id.stored), id);
      }
      expect(translationModels.length, 2 * (kTranslateLanguages.length - 1));
      for (final from in kTranslateLanguages) {
        for (final to in kTranslateLanguages) {
          final route = modelRoute(from.code, to.code);
          if (from == to) {
            expect(route, isEmpty);
            continue;
          }
          expect(route.first.from, from.code);
          expect(route.last.to, to.code);
          expect(route.length, {from.code, to.code}.contains('en') ? 1 : 2);
        }
      }
      for (final model in translationModels) {
        final kinds = model.files.map((f) => f.name.split('.').first).toSet();
        expect(kinds, containsAll(['model', 'lex']));
        expect(
          kinds,
          anyOf(contains('vocab'), containsAll(['srcvocab', 'trgvocab'])),
        );
        for (final file in model.files) {
          expect(
            file.url,
            startsWith('https://firefox-settings-attachments.cdn.mozilla.net/'),
          );
          expect(file.sha256, matches(r'^[a-f0-9]{64}$'));
          expect(file.bytes, greaterThan(0));
        }
      }
    },
  );

  test(
    'direct and pivot reuse verified models, then evict unused ones',
    () async {
      store.models.addAll([zhEn, enFr]);
      final result = await engine.translate(text: '你好', targetLang: 'en-US');
      expect(result.detectedSource, 'zh');
      expect(result.text, 'hello');
      await engine.translate(text: '你好', targetLang: 'fr');
      expect(runtime.routes.last, [zhEn, enFr]);
      expect(store.verifications, 2);
      await engine.testRoute('en', 'fr');
      expect(runtime.loaded, [enFr]);
      expect(runtime.releases, 1);
      expect(runtime.detections, 2);
    },
  );

  test('unknown, unsupported and missing do not guess or download', () async {
    runtime.detected = null;
    await expectLater(
      engine.translate(text: 'Hi', targetLang: 'zh'),
      fails(LocalModelError.unknownLanguage),
    );
    await expectLater(
      engine.translate(text: 'Hi', sourceLang: 'en', targetLang: 'xy'),
      fails(LocalModelError.unsupported),
    );
    await expectLater(
      engine.translate(text: 'Hi', sourceLang: 'en', targetLang: 'fr'),
      fails(LocalModelError.missing),
    );
    expect(store.installs, 0);
    expect(runtime.routes, isEmpty);
  });

  test(
    'same language skips inference, invalid input and empty output fail closed',
    () async {
      final same = await engine.translate(text: '你好', targetLang: 'zh');
      expect(same.text, '你好');
      expect(runtime.routes, isEmpty);
      await expectLater(
        engine.translate(text: 'abc\u0000def', targetLang: 'en'),
        fails(LocalModelError.inference),
      );
      store.models.add(zhEn);
      runtime.output = '   ';
      await expectLater(
        engine.translate(text: '你好', targetLang: 'en'),
        fails(LocalModelError.inference),
      );
    },
  );

  test(
    'concurrent downloads share progress and cancelled jobs can restart',
    () async {
      store.gate = Completer<void>();
      final first = engine.download(zhEn);
      expect(identical(first, engine.download(zhEn)), isTrue);
      expect(engine.progress(zhEn), greaterThan(0));
      engine.cancel(zhEn);
      await expectLater(first, fails(LocalModelError.cancelled));
      expect(engine.progress(zhEn), isNull);
      expect(engine.installed(zhEn), isFalse);
      store.gate = null;
      await engine.download(zhEn);
      expect(store.installs, 2);
      expect(engine.installed(zhEn), isTrue);
    },
  );

  test('delete waits for active translation then releases its model', () async {
    store.models.add(zhEn);
    await engine.refresh();
    runtime.translating = Completer<void>();
    final busy = engine.translate(text: '你好', targetLang: 'en');
    await Future<void>.delayed(Duration.zero);
    expect(runtime.loaded, [zhEn]);
    final deletion = engine.delete(zhEn);
    expect(engine.deleting(zhEn), isTrue);
    expect(runtime.releases, 0);
    runtime.translating!.complete();
    await busy;
    await deletion;
    expect(runtime.loaded, isEmpty);
    expect(engine.installed(zhEn), isFalse);
    await expectLater(
      engine.testRoute('zh', 'en'),
      fails(LocalModelError.missing),
    );
  });

  test('unsupported platforms never initialize the native runtime', () async {
    final disabled = LocalModelEngine(
      store: store,
      runtime: runtime,
      checkSupport: () async => false,
    );
    await expectLater(
      disabled.translate(text: '你好', targetLang: 'en'),
      fails(LocalModelError.unsupported),
    );
    expect(runtime.detections, 0);
  });
}
