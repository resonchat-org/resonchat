// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:resonchat/net/app_network.dart';

/// Translation errors reach the chat UI. Never include a server response,
/// request URL or JSON parser excerpt that could reveal private text.
Future<Map<String, dynamic>> postTranslation({
  required String service,
  required Uri endpoint,
  required Map<String, Object> body,
  String? authorization,
  http.Client? client,
  Duration timeout = const Duration(seconds: 45),
}) async {
  final request = http.Request('POST', endpoint)
    ..followRedirects = false
    ..headers['Content-Type'] = 'application/json; charset=utf-8'
    ..body = jsonEncode(body);
  if (authorization != null) request.headers['Authorization'] = authorization;
  final transport = client ?? appNetwork.createHttpClient();
  try {
    final http.Response response;
    try {
      response = await transport
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      throw StateError('$service timed out');
    } catch (_) {
      throw StateError('$service request failed');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('$service HTTP ${response.statusCode}');
    }
    final Object? data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw StateError('$service returned invalid JSON');
    }
    if (data is! Map<String, dynamic>) {
      throw StateError('$service returned an unexpected response');
    }
    return data;
  } finally {
    if (client == null) transport.close();
  }
}
