// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// URL helpers translated from Untracker Builtins / Copinc Url.java
// (no QuickJS — native Dart only).

/// Hierarchical URL with Untracker-style match / query helpers.
class TrackUrl {
  TrackUrl(String url) : uri = Uri.parse(url);

  TrackUrl.fromUri(this.uri);

  final Uri uri;

  @override
  String toString() => uri.toString();

  /// Full-string match like Java `Pattern.matches` / Untracker `Regex.matches`.
  bool matches(
    String? hostPattern, [
    String? encodedPathPattern,
    String? encodedQueryPattern,
    String? encodedFragmentPattern,
  ]) {
    if (hostPattern != null) {
      final host = uri.host;
      if (host.isEmpty || !_fullMatch(hostPattern, host)) return false;
    }
    if (encodedPathPattern != null) {
      final path = uri.path.isEmpty ? '/' : uri.path;
      if (!_fullMatch(encodedPathPattern, path)) return false;
    }
    if (encodedQueryPattern != null) {
      final q = uri.query;
      if (q.isNotEmpty && !_fullMatch(encodedQueryPattern, q)) return false;
    }
    if (encodedFragmentPattern != null) {
      final f = uri.fragment;
      if (f.isNotEmpty && !_fullMatch(encodedFragmentPattern, f)) {
        return false;
      }
    }
    return true;
  }

  static bool _fullMatch(String pattern, String input) =>
      RegExp('^(?:$pattern)\$', caseSensitive: false).hasMatch(input);

  String get encodedPath => uri.path.isEmpty ? '/' : uri.path;

  String? queryParameter(String key) => uri.queryParameters[key];

  TrackUrl setEncodedPath(String encodedPath) {
    return TrackUrl.fromUri(uri.replace(path: encodedPath));
  }

  TrackUrl setEncodedQuery(String? encodedQuery) {
    if (encodedQuery == null || encodedQuery.isEmpty) {
      return TrackUrl.fromUri(
        Uri(
          scheme: uri.scheme,
          userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
          host: uri.host,
          port: uri.hasPort ? uri.port : null,
          path: uri.path,
          fragment: uri.hasFragment ? uri.fragment : null,
        ),
      );
    }
    return TrackUrl.fromUri(uri.replace(query: encodedQuery));
  }

  TrackUrl removeQueryParameters(String keyPattern, [String? valuePattern]) =>
      _filterQuery(keyPattern, valuePattern, invertMatch: false);

  TrackUrl retainQueryParameters(String keyPattern, [String? valuePattern]) =>
      _filterQuery(keyPattern, valuePattern, invertMatch: true);

  TrackUrl _filterQuery(
    String keyPattern,
    String? valuePattern, {
    required bool invertMatch,
  }) {
    if (!uri.hasQuery) return this;
    final keyRe = RegExp('^(?:$keyPattern)\$', caseSensitive: false);
    final valueRe = valuePattern == null
        ? null
        : RegExp('^(?:$valuePattern)\$', caseSensitive: false);
    // Match decoded fields but keep the original order, duplicate keys,
    // bare flags and escapes of the parameters that survive.
    final parts = uri.query.split('&');
    final kept = <String>[];
    for (final part in parts) {
      final eq = part.indexOf('=');
      final key = eq < 0 ? part : part.substring(0, eq);
      final value = eq < 0 ? '' : part.substring(eq + 1);
      try {
        final matches =
            keyRe.hasMatch(Uri.decodeQueryComponent(key)) &&
            (valueRe == null ||
                valueRe.hasMatch(Uri.decodeQueryComponent(value)));
        if (matches != invertMatch) continue;
      } on FormatException {
        // Preserve opaque, non-UTF-8 fields without aborting the send.
      }
      kept.add(part);
    }
    return kept.length == parts.length ? this : setEncodedQuery(kept.join('&'));
  }
}

/// Collapse empty path segments (`//` → `/`) and `.` / `..` like Java
/// [URI.normalize], so tracking detection is not confused with mere
/// path regularization.
String normalizeUrlString(String url) {
  final uri = Uri.parse(url);
  if (!uri.hasScheme || uri.host.isEmpty) return url;
  final segments = <String>[];
  for (final seg in uri.path.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (segments.isNotEmpty) segments.removeLast();
      continue;
    }
    segments.add(seg);
  }
  final path = uri.path.endsWith('/') && segments.isNotEmpty
      ? '/${segments.join('/')}/'
      : (segments.isEmpty
            ? (uri.path.startsWith('/') ? '/' : '')
            : '/${segments.join('/')}');
  return uri.replace(path: path.isEmpty ? '/' : path).toString();
}
