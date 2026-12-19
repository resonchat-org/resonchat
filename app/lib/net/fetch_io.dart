// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:resonchat/net/app_network.dart';

Future<({int status, Map<String, String> headers, String body, String url})>
untrackFetch(String url, {required bool followRedirects}) async {
  final client = appNetwork.createHttpClient();
  try {
    final request = http.Request('GET', Uri.parse(url))
      ..followRedirects = followRedirects;
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 30));
    return (
      status: response.statusCode,
      headers: response.headers,
      body: await response.stream.transform(utf8.decoder).join(),
      url: switch (response) {
        http.BaseResponseWithUrl(:final url) => url.toString(),
        _ => url,
      },
    );
  } finally {
    client.close();
  }
}
