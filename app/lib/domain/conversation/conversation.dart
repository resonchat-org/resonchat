// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';

/// An inbox row paired with the account needed to open it.
class AccountChat {
  const AccountChat({required this.account, required this.chat});
  final Account account;
  final Conversation chat;
  ChatRef get ref => ChatRef(accountId: account.id, conversationId: chat.id);
}

/// The current list summary for one direct chat or room within an account.
class Conversation {
  const Conversation({
    required this.id,
    required this.conversationName,
    required this.lastActivity,
    this.localNickname = '',
    this.isGroup = false,
    this.pinned = false,
    this.archived = false,
    this.lastReadAt,
    this.lastReadId,
    this.unreadCount = 0,
    this.unreadMentions = 0,
    this.canEncrypt = true,
    this.notifyMode = ChatNotifyMode.all,
  });
  final String id;
  final String localNickname;
  final String conversationName;
  final DateTime lastActivity;
  final bool isGroup;
  final bool pinned;
  final bool archived;
  final DateTime? lastReadAt;
  final int? lastReadId;
  final int unreadCount;
  final int unreadMentions;
  bool get hasUnread => unreadCount > 0 || unreadMentions > 0;
  final bool canEncrypt;
  final ChatNotifyMode notifyMode;
}

/// Lists and searches conversations and manages pinning, archiving and notifications.
abstract interface class ConversationService {
  /// Current sending mode for review. Null means the destination is unavailable.
  Future<bool?> sendsEncrypted(String id);

  /// Searches message history across this account or just [conversationId].
  Stream<List<MessageMatch>> search(
    String needle, {
    String? conversationId,
    HistoryFilter filter = noFilter,
  });

  /// Watches either archived or active conversations for this account.
  Stream<List<Conversation>> watch({required bool archived});

  /// The local PNG thumbnail for this chat, without a network request.
  Future<Uint8List?> cachedAvatar(String id);

  Future<void> pin(String id, bool pinned);
  Future<void> setNotifyMode(String id, ChatNotifyMode mode);

  /// Moves [id] out of the active inbox without deleting its history.
  Future<void> archive(String id);

  /// Returns the archived conversation [id] to the active inbox.
  Future<void> restore(String id);
  Future<void> setUnread(String id, bool unread);
}

enum HistoryType { any, text, image, audio, video, file, link }

typedef HistoryFilter = ({
  String sender,
  DateTime? start,
  DateTime? end,
  HistoryType type,
  bool allMatches,
});
const HistoryFilter noFilter = (
  sender: '',
  start: null,
  end: null,
  type: HistoryType.any,
  allMatches: false,
);

extension HistoryMatching on HistoryFilter {
  bool matches({
    required String author,
    required DateTime time,
    required String body,
    required String mime,
    required bool attached,
  }) {
    if (start != null && time.isBefore(start!) ||
        end != null && !time.isBefore(end!)) {
      return false;
    }
    if (sender.isNotEmpty &&
        !author.toLowerCase().contains(sender.toLowerCase())) {
      return false;
    }
    return switch (type) {
      HistoryType.any => true,
      HistoryType.text => !attached,
      HistoryType.file => attached,
      HistoryType.link => RegExp(
        r'https?://',
        caseSensitive: false,
      ).hasMatch(body),
      _ => mime.toLowerCase().startsWith('${type.name}/'),
    };
  }
}

class MessageMatch {
  const MessageMatch({
    required this.ref,
    required this.anchor,
    required this.body,
    required this.timestamp,
    required this.incoming,
  });
  final ChatRef ref;
  final String anchor;
  final String body;
  final DateTime timestamp;
  final bool incoming;
}
