// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Session handlers can run before Flutter mounts or while the app is hidden.
class ConversationVisibility {
  bool foreground = true;
  String? _openChatKey;
  bool _atLatest = false;

  String? get openChatKey => _openChatKey;

  /// Whether [key] is visible at its newest message while the app is in front.
  bool isReading(String key) => foreground && _atLatest && _openChatKey == key;

  void show(String key, {required bool atLatest}) {
    _openChatKey = key;
    _atLatest = atLatest;
  }

  void hide(String key) {
    if (_openChatKey == key) _openChatKey = null;
  }
}
