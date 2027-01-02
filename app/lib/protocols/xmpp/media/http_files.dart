// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// App-layer HTTP I/O on top of moxxmpp's XEP-0363 manager.
//
// Slot discovery / request: [HttpFileUploadManager] (vendor/moxxmpp).
// OOB parse/send: [OOBManager] (XEP-0066).
// PUT/GET + Conversations aesgcm://: here (same split as Conversations
// HttpUploadManager vs HttpUploadConnection / HttpDownloadConnection).

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:mime/mime.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:path/path.dart' as p;

import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/media/aesgcm_url.dart';

final _log = Logger('HttpFiles');

String _opaqueUploadName() => List<int>.generate(
  16,
  (_) => math.Random.secure().nextInt(256),
).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

/// Result of a successful upload ready to put in a message body / OOB.
class UploadedFile {
  const UploadedFile({
    required this.shareUrl,
    required this.mime,
    required this.fileName,
    required this.size,
    required this.encrypted,
  });

  /// https://… or aesgcm://…#iv+key for the peer.
  final String shareUrl;
  final String mime;
  final String fileName;
  final int size;
  final bool encrypted;
}

/// PUT whose body is yielded in chunks so [onProgress] tracks the upload.
///
/// [http.Client.send] pulls this stream while writing the socket, so each
/// yield is bytes the client has accepted rather than the whole buffer at once.
class _ChunkedPut extends http.BaseRequest {
  _ChunkedPut(this.body, this.onProgress, Uri url) : super('PUT', url);

  final Uint8List body;
  final void Function(int sent, int total)? onProgress;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_chunks());
  }

  Stream<List<int>> _chunks() async* {
    const size = 16 * 1024;
    final total = body.length;
    var sent = 0;
    onProgress?.call(0, total);
    for (var i = 0; i < total; i += size) {
      final end = i + size < total ? i + size : total;
      yield Uint8List.sublistView(body, i, end);
      sent = end;
      onProgress?.call(sent, total);
    }
  }
}

/// Opaque local media handle (native file path or browser storage key).
class CachedMedia {
  const CachedMedia(this.path, {this.facts});
  final MediaFacts? facts;
  final String path;
}

/// PUT/GET + aesgcm around moxxmpp [HttpFileUploadManager].
class HttpFileService {
  HttpFileService(this._connection);

  final XmppConnection? Function() _connection;

  HttpFileUploadManager? get _upload => _connection()
      ?.getManagerById<HttpFileUploadManager>(httpFileUploadManager);

  /// Delegates to [HttpFileUploadManager.isSupported].
  Future<bool> isAvailable() async {
    final m = _upload;
    if (m == null) return false;
    try {
      return await m.isSupported();
    } catch (e) {
      _log.warning('HTTP upload discovery failed: $e');
      return false;
    }
  }

  /// Slot via XEP-0363, then HTTP PUT. When [encrypt], Conversations aesgcm.
  ///
  /// [onProgress] is `(sent, total)` of the bytes handed to the PUT body.
  /// The total is the ciphertext length when [encrypt] is set.
  Future<UploadedFile> uploadBytes(
    Uint8List clear, {
    required String fileName,
    required bool encrypt,
    bool opaque = false,
    String? mimeOverride,
    void Function(int sent, int total)? onProgress,
  }) async {
    final m = _upload;
    if (m == null) throw StateError('HttpFileUploadManager not registered');

    final name = p.basename(fileName);
    final uploadName = opaque ? _opaqueUploadName() : name;
    final mime = opaque
        ? 'application/octet-stream'
        : (mimeOverride ??
              lookupMimeType(fileName) ??
              'application/octet-stream');

    late final Uint8List body;
    Uint8List? keyIv;
    if (encrypt) {
      keyIv = AesGcmUrl.newKeyAndIv();
      body = await AesGcmFileCrypto.encrypt(clear, keyIv);
    } else {
      body = clear;
    }

    final slotResult = await m.requestUploadSlot(
      uploadName,
      body.length,
      contentType: mime,
    );
    if (!slotResult.isType<HttpFileUploadSlot>()) {
      throw StateError('upload slot failed: ${slotResult.dataRuntimeType}');
    }
    final slot = slotResult.get<HttpFileUploadSlot>();

    final client = appNetwork.createHttpClient();
    late final http.Response put;
    try {
      final request = _ChunkedPut(body, onProgress, Uri.parse(slot.putUrl))
        ..contentLength = body.length
        ..headers.addAll({'Content-Type': mime, ...slot.headers});
      put = await http.Response.fromStream(await client.send(request));
    } finally {
      client.close();
    }
    if (put.statusCode != 200 && put.statusCode != 201) {
      throw http.ClientException(
        'upload PUT failed with ${put.statusCode}',
        Uri.parse(slot.putUrl),
      );
    }

    final share = keyIv == null
        ? slot.getUrl
        : AesGcmUrl.toAesGcmUrl(slot.getUrl, keyIv);
    _log.info('uploaded $name (${body.length} B, encrypt=$encrypt)');
    return UploadedFile(
      shareUrl: share,
      mime: mime,
      fileName: name,
      size: clear.length,
      encrypted: keyIv != null,
    );
  }

  /// Download [shareUrl] into the media store; decrypt when aesgcm.
  ///
  /// When [maxBytes] is set and positive, stop without writing a file if the
  /// declared or received length exceeds it ([DownloadTooLarge]).
  Future<CachedMedia> downloadToCache(
    String shareUrl, {
    String? preferredName,
    int? maxBytes,
  }) async {
    final https = AesGcmUrl.httpsUri(shareUrl);
    final client = appNetwork.createHttpClient();
    late Uint8List bytes;
    try {
      final resp = await client.send(http.Request('GET', https));
      bytes = await readMediaResponse(resp, maxBytes: maxBytes);
    } finally {
      client.close();
    }
    final frag = Uri.tryParse(AesGcmUrl.primaryUrl(shareUrl))?.fragment;
    if (frag != null && frag.isNotEmpty && AesGcmUrl.isAesGcm(shareUrl)) {
      bytes = await AesGcmFileCrypto.decrypt(bytes, frag);
    }

    final base =
        preferredName ??
        p.basename(https.path).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final path = await mediaStore.writeBytes(
      bytes,
      base.isEmpty ? 'file' : base,
    );
    return CachedMedia(path, facts: MediaProbe.inspect(bytes));
  }

  /// Download a plain `http(s)` resource into memory, bounded by [maxBytes].
  ///
  /// Used for XEP-0449 stickers: unlike [downloadToCache] the caller verifies
  /// the pack hash and decoder policy before deciding whether to keep the
  /// bytes, so this must not write an unverified file into the media store.
  Future<Uint8List> fetchBytes(String url, {int? maxBytes}) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      throw const FormatException('Unsupported sticker source');
    }
    final client = appNetwork.createHttpClient();
    try {
      final resp = await client
          .send(http.Request('GET', uri))
          .timeout(const Duration(seconds: 20));
      return await readMediaResponse(resp, maxBytes: maxBytes);
    } finally {
      client.close();
    }
  }

  /// Copy local bytes into the media cache (outgoing preview / reopen).
  Future<CachedMedia> cacheLocalBytes(
    Uint8List bytes, {
    String? preferredName,
  }) async {
    final path = await mediaStore.writeBytes(bytes, preferredName ?? 'file');
    return CachedMedia(path, facts: MediaProbe.inspect(bytes));
  }
}
