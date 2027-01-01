// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/translate/local_models.dart';

const _timeout = Duration(seconds: 45);
final _safeName = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$');

class NativeModelStore implements LocalModelStore {
  NativeModelStore({
    Future<Directory> Function()? supportDirectory,
    http.Client Function()? clientFactory,
  }) : _support = supportDirectory ?? getApplicationSupportDirectory,
       _client = clientFactory ?? appNetwork.createHttpClient;

  final Future<Directory> Function() _support;
  final http.Client Function() _client;
  final _downloads = <(String, String), _Download>{};

  Future<Directory> _directory(TranslationModel model) async {
    if (!_safeName.hasMatch(model.id) ||
        !_safeName.hasMatch(model.version) ||
        model.files.isEmpty ||
        model.files.any((f) => !_safeName.hasMatch(f.name) || f.bytes <= 0) ||
        model.files.map((f) => f.name.toLowerCase()).toSet().length !=
            model.files.length) {
      throw LocalModelException(LocalModelError.corrupt, model);
    }
    final root = p.join((await _support()).absolute.path, 'translation_models');
    final pair = p.join(root, model.id);
    for (final path in [root, pair]) {
      if (await FileSystemEntity.isLink(path)) {
        throw LocalModelException(LocalModelError.corrupt, model);
      }
    }
    return Directory(p.join(pair, model.version));
  }

  @override
  Future<bool> installed(TranslationModel model) async {
    try {
      await _check(model, await _directory(model), verify: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String> verifiedDirectory(TranslationModel model) async {
    try {
      final dir = await _directory(model);
      await _check(model, dir, verify: true);
      return dir.path;
    } on LocalModelException {
      rethrow;
    } catch (_) {
      throw LocalModelException(LocalModelError.corrupt, model);
    }
  }

  Future<void> _check(
    TranslationModel model,
    Directory dir, {
    required bool verify,
  }) async {
    final type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      throw LocalModelException(LocalModelError.missing, model);
    }
    if (type != FileSystemEntityType.directory) {
      throw LocalModelException(LocalModelError.corrupt, model);
    }
    for (final spec in model.files) {
      final file = File(p.join(dir.path, spec.name));
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.length() != spec.bytes) {
        throw LocalModelException(LocalModelError.corrupt, model);
      }
      if (verify) await _verify(model, spec, file.openRead());
    }
  }

  @override
  Future<void> install(TranslationModel model, void Function(int) onBytes) {
    final key = (model.id, model.version);
    final active = _downloads[key];
    if (active != null) {
      active.listeners.add(onBytes);
      return active.done;
    }
    final job = _downloads[key] = _Download(model, onBytes);
    return job.done = _install(job).whenComplete(() => _downloads.remove(key));
  }

  @override
  void cancel(TranslationModel model) =>
      _downloads[(model.id, model.version)]?.cancel();

  Future<void> _install(_Download job) async {
    final model = job.model;
    Directory? stage;
    http.Client? client;
    try {
      final dir = await _directory(model);
      final parent = await dir.parent.create(recursive: true);
      final prefix = '.staging-${model.version}-';
      await for (final entry in parent.list(followLinks: false)) {
        if (entry is Directory && p.basename(entry.path).startsWith(prefix)) {
          await entry.delete(recursive: true);
        }
      }
      job.checkCancelled();
      // Never replace an intact installation, even if the UI cache is stale.
      try {
        await _check(model, dir, verify: true);
        job.checkCancelled();
        job.advance(model.bytes);
        return;
      } on LocalModelException catch (e) {
        if (e.error != LocalModelError.corrupt &&
            e.error != LocalModelError.missing) {
          rethrow;
        }
      }
      stage = await parent.createTemp(prefix);
      client = _client();
      for (final spec in model.files) {
        job.checkCancelled();
        final file = File(p.join(stage.path, spec.name));
        final output = await file.open(mode: FileMode.write);
        try {
          final body = await job.request(client, spec);
          await _verify(model, spec, body, output: output, job: job);
          await output.flush();
        } finally {
          await output.close();
        }
      }
      job.checkCancelled();
      // Only an incomplete/corrupt copy of this exact version can be here.
      if (await dir.exists()) await dir.delete(recursive: true);
      job.checkCancelled();
      await stage.rename(dir.path);
      stage = null;
    } catch (e) {
      job.checkCancelled();
      if (e is LocalModelException) rethrow;
      throw LocalModelException(LocalModelError.download, model);
    } finally {
      client?.close();
      if (stage != null) {
        try {
          await stage.delete(recursive: true);
        } on FileSystemException {
          // The next install sweeps leftover staging directories.
        }
      }
    }
  }

  @override
  Future<void> delete(TranslationModel model) async {
    final dir = await _directory(model);
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}

/// One bounded pass for both downloaded bytes and subsequent disk checks.
Future<void> _verify(
  TranslationModel model,
  ModelFile spec,
  Stream<List<int>> body, {
  RandomAccessFile? output,
  _Download? job,
}) async {
  final sink = Sha256().newHashSink();
  final chunks = StreamIterator(body);
  job?.chunks = chunks;
  var bytes = 0;
  try {
    job?.checkCancelled();
    while (await chunks.moveNext()) {
      job?.checkCancelled();
      final chunk = chunks.current;
      bytes += chunk.length;
      if (bytes > spec.bytes) {
        throw LocalModelException(LocalModelError.corrupt, model);
      }
      sink.add(chunk);
      if (output != null) await output.writeFrom(chunk);
      job?.advance(chunk.length);
    }
  } finally {
    job?.chunks = null;
    await chunks.cancel();
    sink.close();
  }
  job?.checkCancelled();
  final hash = await sink.hash();
  final digest = hash.bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  if (bytes != spec.bytes || digest != spec.sha256.toLowerCase()) {
    throw LocalModelException(LocalModelError.corrupt, model);
  }
}

class _Download {
  _Download(this.model, void Function(int) listener) : listeners = {listener};

  final TranslationModel model;
  final Set<void Function(int)> listeners;
  final _cancelled = Completer<void>();
  late final Future<void> done;
  StreamIterator<List<int>>? chunks;
  int _received = 0;

  void cancel() {
    if (_cancelled.isCompleted) return;
    _cancelled.complete();
    unawaited(chunks?.cancel());
  }

  void checkCancelled() {
    if (_cancelled.isCompleted) {
      throw LocalModelException(LocalModelError.cancelled, model);
    }
  }

  void advance(int count) {
    _received += count;
    for (final listener in listeners.toList()) {
      listener(_received);
    }
  }

  Future<Stream<List<int>>> request(http.Client client, ModelFile spec) async {
    checkCancelled();
    final uri = Uri.parse(spec.url);
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw LocalModelException(LocalModelError.download, model);
    }
    final request = http.Request('GET', uri)..followRedirects = false;
    final response = await Future.any<http.StreamedResponse>([
      client.send(request).timeout(_timeout),
      _cancelled.future.then(
        (_) => throw LocalModelException(LocalModelError.cancelled, model),
      ),
    ]);
    final responseUri = switch (response) {
      http.BaseResponseWithUrl(:final url) => url,
      _ => uri,
    };
    if (response.statusCode != 200 ||
        response.isRedirect ||
        responseUri != uri ||
        response.contentLength != null &&
            response.contentLength != spec.bytes) {
      await response.stream.listen(null).cancel();
      throw LocalModelException(LocalModelError.download, model);
    }
    return response.stream.timeout(_timeout);
  }
}
