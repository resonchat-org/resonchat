// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

typedef SavedSticker = ({int id, Uint8List image});

class StickerSave {
  const StickerSave({required this.id, required this.hashMatched});

  final int id;

  /// An existing row already had this exact image hash.
  final bool hashMatched;
}
