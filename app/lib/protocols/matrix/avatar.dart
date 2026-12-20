// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:matrix/matrix.dart' as mx;

Future<Uint8List?> matrixThumbnail(mx.Client client, Uri? uri) async {
  if (uri == null ||
      uri.scheme != 'mxc' ||
      uri.host.isEmpty ||
      uri.pathSegments.length != 1) {
    return null;
  }
  try {
    return (await client.getContentThumbnail(
      uri.authority,
      uri.pathSegments.single,
      128,
      128,
    )).data;
  } catch (_) {
    return null;
  }
}
