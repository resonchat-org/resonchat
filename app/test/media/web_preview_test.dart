// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;

import 'package:resonchat/domain/messaging/link_preview.dart';
import 'package:resonchat/media/web_preview.dart';

const url = 'https://example.org/story#section';
final approval = const LinkPreviewPolicy(previewsEnabled: true).mayFetch(
  context: const PreviewContext(sender: 'alice'),
  url: url,
) as PreviewAllowed;

http.Response page(String head) => http.Response(
  '<head>$head</head>',
  200,
  headers: {'content-type': 'text/html; charset=utf-8'},
);
void main() {
  test('Open Graph is preferred, thumbnails are bounded and simultaneous readers share requests', () async {
    final requests = <String>[];
    final cache = WebPreviewCache(
      WebPreviewFetcher(
        client: () => MockClient((request) async {
          requests.add(request.url.toString());
          expect(request.followRedirects, isFalse);
          if (request.url.path == '/pic.png') {
            return http.Response.bytes(
              image.encodePng(image.Image(width: 200, height: 220)),
              200,
              headers: {'content-type': 'image/png'},
            );
          }
          return page(
            '<title>fallback</title><meta property="og:title" content="A &amp; B"><meta name="description" content="Details"><meta property="og:image" content="/pic.png">',
          );
        }),
      ),
    );
    addTearDown(cache.close);
    final result = await Future.wait([
      cache.load(approval),
      cache.load(approval),
    ]);
    expect(result.first?.displayTitle, 'A & B');
    expect(result.first?.displayDescription, 'Details');
    expect(result.first?.url, url);
    expect(image.decodePng(result.first!.thumbnail!.bytes!)!.width, 200);
    expect(await cache.load(approval), same(result.first));
    expect(requests, [
      'https://example.org/story',
      'https://example.org/pic.png',
    ]);
  });
  test('a compressed PNG above four megapixels is kept for display-size decoding', () async {
    final png = image.encodePng(image.Image(width: 2001, height: 2000));
    expect(png.length, lessThan(kMaxInlineThumbnailBytes));
    var count = 0;
    final fetcher = WebPreviewFetcher(
      client: () => MockClient((request) async {
        count++;
        if (request.url.host == '127.0.0.1') {
          return http.Response.bytes(
            png,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return page(
          '<title>Hello</title><meta property="og:image" content="https://127.0.0.1/a"></head>${'a' * 200000}',
        );
      }),
    );
    addTearDown(fetcher.close);
    final card = await fetcher.fetch(approval);
    expect(card.displayTitle, 'Hello');
    expect(card.thumbnail?.bytes, png);
    expect(count, 2);
  });
  test('redirects reach LAN addresses and failures are cached', () async {
    var count = 0;
    final cache = WebPreviewCache(
      WebPreviewFetcher(
        client: () => MockClient.streaming((request, body) async {
          count++;
          if (count == 2) {
            expect(request.url.host, '10.1.2.3');
            return http.StreamedResponse(const Stream.empty(), 404);
          }
          return http.StreamedResponse(
            Stream.value(utf8.encode('')),
            302,
            isRedirect: true,
            headers: {'location': 'https://10.1.2.3/path'},
          );
        }),
      ),
    );
    addTearDown(cache.close);
    expect(await cache.load(approval), isNull);
    expect(await cache.load(approval), isNull);
    expect(count, 2);
  });
}
