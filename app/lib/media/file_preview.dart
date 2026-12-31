// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Gajim `preview_max_file_size`: one cap for automatic preview downloads of
// images and other files. 0 turns automatic download off.

import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:resonchat/persistence/global/global_database.dart';

const previewMaxFileSizeKey = 'pref_preview_max_file_size';

/// Gajim default: 10 MiB.
const kDefaultPreviewMaxFileSize = 10485760;

/// Gajim File Size Limit choices, in bytes. 0 = no automatic preview.
const previewMaxFileSizeChoices = <int>[
  0,
  262144,
  524288,
  1048576,
  5242880,
  10485760,
  26214400,
];

Future<int> loadPreviewMaxFileSize([GlobalDatabase? prefs]) async {
  final raw = await (prefs ?? globalDatabase).preferencesDao.getString(
    previewMaxFileSizeKey,
  );
  final parsed = int.tryParse(raw ?? '');
  if (parsed == null || !previewMaxFileSizeChoices.contains(parsed)) {
    return kDefaultPreviewMaxFileSize;
  }
  return parsed;
}

Future<void> savePreviewMaxFileSize(int bytes, [GlobalDatabase? prefs]) {
  final stored = previewMaxFileSizeChoices.contains(bytes)
      ? bytes
      : kDefaultPreviewMaxFileSize;
  return (prefs ?? globalDatabase).preferencesDao.setString(
    previewMaxFileSizeKey,
    '$stored',
  );
}

/// Automatic preview stopped because the body is larger than the cap.
class DownloadTooLarge implements Exception {
  DownloadTooLarge(this.bytes);
  final int bytes;

  @override
  String toString() => 'DownloadTooLarge($bytes)';
}

/// Enforce the cap while streaming, even without a reliable Content-Length.
Future<Uint8List> readMediaResponse(
  http.StreamedResponse response, {
  int? maxBytes,
}) async {
  final declared = response.contentLength;
  if (response.statusCode != 200 && response.statusCode != 206 ||
      (maxBytes != null && declared != null && declared > maxBytes)) {
    await response.stream.listen(null).cancel();
    if (response.statusCode != 200 && response.statusCode != 206) {
      throw http.ClientException(
        'Download failed with ${response.statusCode}',
        response.request?.url,
      );
    }
    throw DownloadTooLarge(declared!);
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response.stream) {
    final total = bytes.length + chunk.length;
    if (maxBytes != null && total > maxBytes) throw DownloadTooLarge(total);
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}
