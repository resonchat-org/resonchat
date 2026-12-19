// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';

class AccountChat {
  const AccountChat({required this.account, required this.chat});
  final Account account;
  final Conversation chat;
  ChatRef get ref => ChatRef(accountId: account.id, conversationId: chat.id);
}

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
  final int unreadCount;
  final int unreadMentions;
  final bool canEncrypt;
  final ChatNotifyMode notifyMode;
}

abstract interface class ConversationService {
  Stream<List<MessageMatch>> search(String needle, {String? conversationId});
  Stream<List<Conversation>> watch({required bool archived});
  Future<void> pin(String id, bool pinned);
  Future<void> setNotifyMode(String id, ChatNotifyMode mode);
  Future<void> archive(String id);
  Future<void> restore(String id);
  Future<void> setUnread(String id, bool unread);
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
