// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/legacy.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';

/// The desktop workspace retains one selection. Mobile keeps it on the route.
/// Publish the key, message and thread together, even for same-chat jumps.
final selectedChatArgsProvider = StateProvider<OpenChatArgs?>((ref) => null);

/// Route and split-pane selection for the same conversation.
class OpenChatArgs {
  const OpenChatArgs(
    this.chatKey, {
    this.focusMessageAnchor,
    this.threadId,
    this.lockThread = false,
  });

  static OpenChatArgs? parse(Object? value) => switch (value) {
    OpenChatArgs args => args,
    ChatRef ref => OpenChatArgs(ref.key),
    String key when key.isNotEmpty => OpenChatArgs(key),
    _ => null,
  };

  final String chatKey;

  /// Scroll target ([unreadAnchorOf] / room stanza-id). Null = open at unread.
  final String? focusMessageAnchor;

  /// RFC 6121 thread to adopt (monocles `EXTRA_THREAD`).
  final String? threadId;

  /// When true with [threadId], filter the list to that thread only.
  final bool lockThread;
}
