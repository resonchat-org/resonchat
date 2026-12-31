// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:pool/pool.dart';

import 'package:resonchat/domain/messaging/link_preview.dart';
import 'package:resonchat/net/app_network.dart';

const _pageLimit = 150 * 1024;
const _timeout = Duration(seconds: 5);

typedef _Page = ({Uri uri, Uint8List bytes, String type});
typedef _Metadata = ({String? title, String? description, String? image});

_Metadata _metadata(Uint8List bytes) {
  final source = utf8.decode(bytes, allowMalformed: true);
  final end = source.indexOf(RegExp('</head>', caseSensitive: false));
  final doc = html.parse(end < 0 ? source : source.substring(0, end));
  final fields = <String, String>{};
  for (final tag in doc.querySelectorAll('meta[content]')) {
    final name = tag.attributes['property'] ?? tag.attributes['name'];
    if (name != null) {
      fields.putIfAbsent(
        name.toLowerCase(),
        () => tag.attributes['content']!.trim(),
      );
    }
  }
  String? text(String? value) => value
      ?.replaceAll(RegExp(r'[\u202a-\u202e\u2066-\u2069]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return (
    title: text(
      fields['og:title'] ??
          fields['twitter:title'] ??
          doc.querySelector('title')?.text,
    ),
    description: text(
      fields['og:description'] ??
          fields['description'] ??
          fields['twitter:description'],
    ),
    image: fields['og:image'] ?? fields['twitter:image'],
  );
}

bool _staticPreview(Uint8List bytes) {
  final decoder = image.findDecoderForData(bytes);
  if (decoder is! image.JpegDecoder &&
      decoder is! image.PngDecoder &&
      decoder is! image.WebPDecoder) {
    return false;
  }
  final info = decoder!.startDecode(bytes);
  return info != null &&
      info.width > 0 &&
      info.height > 0 &&
      info.numFrames <= 1;
}

/// Use the current application route for each request. The requested URL always remains the
/// link target, independent of redirects or the publisher's canonical URL.
class WebPreviewFetcher implements LinkPreviewFetcher {
  WebPreviewFetcher({http.Client Function()? client})
    : _client = client ?? appNetwork.createHttpClient;
  final http.Client Function() _client;
  final _clients = <http.Client>{};
  bool _closed = false;

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close();
    }
  }

  Future<_Page> _get(Uri uri, {bool thumbnail = false}) async {
    if (_closed) throw const FormatException();
    final client = _client();
    _clients.add(client);
    try {
      return await _read(client, uri, thumbnail).timeout(_timeout);
    } finally {
      _clients.remove(client);
      client.close();
    }
  }

  Future<_Page> _read(http.Client client, Uri uri, bool thumbnail) async {
    for (var i = 0; i <= 3; i++) {
      if (_closed || !isFetchableUrl(uri.toString())) {
        throw const FormatException();
      }
      final response = await client.send(
        http.Request('GET', uri.removeFragment())..followRedirects = false,
      );
      if (response.isRedirect) {
        await response.stream.listen(null).cancel();
        final location = response.headers['location'];
        if (location == null) throw const FormatException();
        final next = uri.resolve(location);
        if (uri.scheme == 'https' && next.scheme != 'https') {
          throw const FormatException();
        }
        uri = next;
        continue;
      }
      final type =
          response.headers['content-type']
              ?.split(';')
              .first
              .trim()
              .toLowerCase() ??
          '';
      final picture = const {
        'image/jpeg',
        'image/png',
        'image/webp',
      }.contains(type);
      if (response.statusCode != 200 ||
          (!picture &&
              (thumbnail ||
                  type != 'text/html' && type != 'application/xhtml+xml'))) {
        await response.stream.listen(null).cancel();
        throw const FormatException();
      }
      final limit = picture ? kMaxInlineThumbnailBytes : _pageLimit;
      final data = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (_closed) throw const FormatException();
        final left = limit - data.length;
        if (chunk.length > left) {
          if (picture) throw const FormatException();
          data.add(chunk.sublist(0, left));
          break;
        }
        data.add(chunk);
        if (!picture && data.length == limit) break;
      }
      return (uri: uri, bytes: data.takeBytes(), type: type);
    }
    throw const FormatException();
  }

  @override
  Future<LinkPreview> fetch(PreviewAllowed approved) async {
    final page = await _get(Uri.parse(approved.url));
    final directImage = page.type.startsWith('image/');
    final meta = directImage ? null : await compute(_metadata, page.bytes);
    OutOfBandThumbnail? thumb;
    if (directImage || meta?.image?.isNotEmpty == true) {
      try {
        final uri = directImage ? page.uri : page.uri.resolve(meta!.image!);
        if (directImage || page.uri.scheme == 'http' || uri.scheme == 'https') {
          final picture = directImage ? page : await _get(uri, thumbnail: true);
          if (await compute(_staticPreview, picture.bytes)) {
            thumb = OutOfBandThumbnail(
              uri: uri.toString(),
              bytes: picture.bytes,
              type: picture.type,
            );
          }
        }
      } catch (_) {
        // A missing or malformed image must not discard valid text.
      }
    }
    final data = OutOfBandData.tryParse(
      url: approved.url,
      title: meta?.title,
      description: meta?.description,
      thumbnail: thumb,
    );
    final card = mergePreview(detectedUrl: approved.url, announced: data);
    if (card == null || !card.hasSomethingToShow) throw const FormatException();
    return card;
  }
}

/// Owned by one account session. No browsing history is written to disk.
class WebPreviewCache {
  WebPreviewCache(this.fetcher);
  final WebPreviewFetcher fetcher;
  final _pool = Pool(3);
  final _entries = <String, ({DateTime until, Future<LinkPreview?> result})>{};
  bool _closed = false;

  Future<LinkPreview?> load(PreviewAllowed request) {
    if (_closed) return Future.value(null);
    final now = DateTime.now();
    final cached = _entries.remove(request.url);
    if (cached != null && cached.until.isAfter(now)) {
      _entries[request.url] = cached;
      return cached.result;
    }
    final result = _pool.withResource<LinkPreview?>(() async {
      if (_closed) return null;
      try {
        return await fetcher.fetch(request);
      } catch (_) {
        return null;
      }
    });
    if (_entries.length >= 64) _entries.remove(_entries.keys.first);
    _entries[request.url] = (
      until: now.add(const Duration(minutes: 5)),
      result: result,
    );
    return result;
  }

  void close() {
    _closed = true;
    fetcher.close();
    _entries.clear();
    unawaited(_pool.close());
  }
}
