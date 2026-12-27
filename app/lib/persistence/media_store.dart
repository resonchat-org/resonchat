// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/persistence/media_store_io.dart'
    if (dart.library.js_interop) 'package:resonchat/persistence/media_store_web.dart';

export 'package:resonchat/persistence/media_store_io.dart'
    if (dart.library.js_interop) 'package:resonchat/persistence/media_store_web.dart';

extension DownloadedAttachment on MediaStore {
  /// Publish only after the message transaction commits. The message may
  /// have disappeared or another download may already own its attachment.
  Future<String?> attachDownload(
    String path,
    Future<String?> Function() commit,
  ) async {
    String? retained;
    try {
      retained = await commit();
      return retained;
    } finally {
      if (retained != path) await deletePath(path);
    }
  }
}
