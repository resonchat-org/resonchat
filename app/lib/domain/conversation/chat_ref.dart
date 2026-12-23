// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Identifies one conversation under one local account.
class ChatRef {
  const ChatRef({required this.accountId, required this.conversationId});

  final String accountId;
  final String conversationId;

  /// Opaque route / provider key.
  String get key => '$accountId\x1f$conversationId';

  /// Accepts an existing reference or a [key] with two nonempty components.
  ///
  /// Returns null for malformed route arguments. This does not check whether
  /// the account or conversation still exists.
  static ChatRef? tryParse(Object? raw) {
    if (raw is ChatRef) return raw;
    if (raw is! String || raw.isEmpty) return null;
    final i = raw.indexOf('\x1f');
    if (i <= 0 || i >= raw.length - 1) {
      return null;
    }
    return ChatRef(
      accountId: raw.substring(0, i),
      conversationId: raw.substring(i + 1),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChatRef &&
      other.accountId == accountId &&
      other.conversationId == conversationId;

  @override
  int get hashCode => Object.hash(accountId, conversationId);

  @override
  String toString() => 'ChatRef($accountId, $conversationId)';
}
