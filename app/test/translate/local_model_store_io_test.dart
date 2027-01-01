// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:resonchat/translate/local_model_store_io.dart';
import 'package:resonchat/translate/local_models.dart';

const _weights = ModelFile(
  name: 'model.bin',
  url: 'https://models.example/model.bin',
  bytes: 3,
  sha256: 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
);
const _vocab = ModelFile(
  name: 'vocab.spm',
  url: 'https://models.example/vocab.spm',
  bytes: 1,
  sha256: 'ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb',
);
TranslationModel _model({
  String version = '1.0',
  List<ModelFile> files = const [_weights, _vocab],
}) => TranslationModel(from: 'de', to: 'en', version: version, files: files);

Matcher _fails(LocalModelError error, TranslationModel model) => throwsA(
  isA<LocalModelException>()
      .having((e) => e.error, 'error', error)
      .having((e) => e.model, 'model', same(model)),
);

http.StreamedResponse _ok(http.BaseRequest request) => http.StreamedResponse(
  Stream.fromIterable([
    'a'.codeUnits,
    if (request.url.toString() == _weights.url) 'bc'.codeUnits,
  ]),
  200,
);

void main() {
  final model = _model();
  late Directory support;
  late Directory pair;
  late NativeModelStore store;
  late FutureOr<http.StreamedResponse> Function(http.BaseRequest) respond;
  late List<http.BaseRequest> requests;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('translation-store-');
    addTearDown(() => support.delete(recursive: true));
    pair = Directory(p.join(support.path, 'translation_models', model.id));
    requests = [];
    respond = _ok;
    store = NativeModelStore(
      supportDirectory: () async => support,
      clientFactory: () => MockClient.streaming((request, _) async {
        requests.add(request);
        return respond(request);
      }),
    );
  });

  List<String> entries() =>
      pair.listSync().map((e) => p.basename(e.path)).toList();

  test(
    'publishes all files together, merges installs and reuses verified data',
    () async {
      expect(await store.installed(model), isFalse);
      await expectLater(
        store.verifiedDirectory(model),
        _fails(LocalModelError.missing, model),
      );
      respond = (request) async {
        expect(await store.installed(model), isFalse);
        return _ok(request);
      };
      final first = <int>[];
      final second = <int>[];
      final installing = store.install(model, first.add);
      expect(store.install(_model(), second.add), same(installing));
      await installing;
      expect(first, [1, 3, 4]);
      expect(second, first);
      expect(await store.installed(model), isTrue);
      final dir = await store.verifiedDirectory(model);
      expect(dir, p.join(pair.absolute.path, model.version));
      expect(await File(p.join(dir, _weights.name)).readAsString(), 'abc');
      await store.install(model, (_) {});
      expect(requests.map((r) => r.url.toString()), [_weights.url, _vocab.url]);
      expect(requests.every((r) => !r.followRedirects), isTrue);
      await store.delete(model);
      await store.delete(model);
      expect(await store.installed(model), isFalse);
      expect(await Directory(dir).exists(), isFalse);
    },
  );

  test('quick check only reads sizes; verification detects bit rot and permits repair', () async {
    await store.install(model, (_) {});
    final dir = await store.verifiedDirectory(model);
    final file = File(p.join(dir, _weights.name));
    await file.writeAsString('bad');
    expect(await store.installed(model), isTrue);
    await expectLater(
      store.verifiedDirectory(model),
      _fails(LocalModelError.corrupt, model),
    );
    await file.writeAsString('ab');
    expect(await store.installed(model), isFalse);
    await expectLater(
      store.verifiedDirectory(model),
      _fails(LocalModelError.corrupt, model),
    );
    await store.install(model, (_) {});
    expect(await store.verifiedDirectory(model), dir);
  });

  test('never requests insecure URLs or follows redirects', () async {
    final insecure = _model(
      files: [
        ModelFile(
          name: _weights.name,
          bytes: _weights.bytes,
          sha256: _weights.sha256,
          url: 'http://models.example/model.bin',
        ),
      ],
    );
    await expectLater(
      store.install(insecure, (_) {}),
      _fails(LocalModelError.download, insecure),
    );
    expect(requests, isEmpty);
    respond = (_) => http.StreamedResponse(
      const Stream.empty(),
      302,
      isRedirect: true,
      headers: {'location': 'https://elsewhere.example/file'},
    );
    await expectLater(
      store.install(model, (_) {}),
      _fails(LocalModelError.download, model),
    );
    expect(requests.single.followRedirects, isFalse);
    expect(entries(), isEmpty);
  });

  test(
    'rejects a conflicting Content-Length without consuming the body',
    () async {
      final body = StreamController<List<int>>();
      addTearDown(body.close);
      respond = (_) =>
          http.StreamedResponse(body.stream, 200, contentLength: 4);
      await expectLater(
        store.install(model, (_) {}),
        _fails(LocalModelError.download, model),
      );
      expect(body.hasListener, isFalse);
      expect(entries(), isEmpty);
    },
  );

  for (final data in ['ab', 'abcd', 'xyz']) {
    test('rejects untrusted body $data without a length header', () async {
      respond = (_) => http.StreamedResponse(Stream.value(data.codeUnits), 200);
      final progress = <int>[];
      await expectLater(
        store.install(model, progress.add),
        _fails(LocalModelError.corrupt, model),
      );
      expect(progress, everyElement(lessThanOrEqualTo(_weights.bytes)));
      expect(entries(), isEmpty);
    });
  }

  test(
    'failed update preserves old data and cleans abandoned staging',
    () async {
      await store.install(model, (_) {});
      final dir = await store.verifiedDirectory(model);
      final next = _model(version: '2.0');
      await Directory(p.join(pair.path, '.staging-2.0-abandoned')).create();
      respond = (r) => r.url.toString() == _weights.url
          ? _ok(r)
          : http.StreamedResponse(
              Stream.error(const SocketException('offline')),
              200,
            );
      await expectLater(
        store.install(next, (_) {}),
        _fails(LocalModelError.download, next),
      );
      expect(entries(), [model.version]);
      expect(await store.verifiedDirectory(model), dir);
      expect(await store.installed(next), isFalse);
    },
  );

  test('disk failure at publication does not leave staged files', () async {
    await pair.create(recursive: true);
    final obstacle = File(p.join(pair.path, model.version));
    await obstacle.writeAsString('untouched');
    await expectLater(
      store.install(model, (_) {}),
      _fails(LocalModelError.download, model),
    );
    expect(await obstacle.readAsString(), 'untouched');
    expect(entries(), [model.version]);
  });

  test(
    'cancellation interrupts a stalled body and allows a clean retry',
    () async {
      final body = StreamController<List<int>>();
      addTearDown(body.close);
      final received = Completer<void>();
      respond = (_) => http.StreamedResponse(body.stream, 200);
      final installing = store.install(model, (_) => received.complete());
      body.add('a'.codeUnits);
      await received.future;
      store.cancel(model);
      await expectLater(installing, _fails(LocalModelError.cancelled, model));
      expect(body.hasListener, isFalse);
      expect(entries(), isEmpty);
      respond = _ok;
      await store.install(model, (_) {});
      expect(await store.installed(model), isTrue);
    },
  );

  test('cancellation also interrupts waiting for response headers', () async {
    final started = Completer<void>();
    final pending = Completer<http.StreamedResponse>();
    respond = (_) {
      started.complete();
      return pending.future;
    };
    final installing = store.install(model, (_) {});
    await started.future;
    store.cancel(model);
    await expectLater(installing, _fails(LocalModelError.cancelled, model));
    pending.complete(_ok(requests.single));
    expect(entries(), isEmpty);
  });
}
