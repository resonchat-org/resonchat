// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';

class AccountContact {
  const AccountContact({
    required this.account,
    required this.userId,
    required this.name,
    required this.ref,
    this.mutual = false,
  });
  final Account account;
  final String userId;
  final String name;
  final ChatRef ref;

  /// Both sides have a roster subscription (RFC 6121 `subscription='both'`).
  /// Blog follow suggestions are limited to these contacts.
  final bool mutual;
  String get displayName => name.trim().isEmpty ? userId : name.trim();
}

/// A saved conference or a joined group. Only explicit bookmarks can be removed.
class AccountBookmark {
  const AccountBookmark({
    required this.account,
    required this.roomId,
    required this.displayName,
    required this.open,
    this.autoJoin,
    this.remove,
  });

  final Account account;
  final String roomId;
  final String displayName;

  /// Null for joined rooms without a separate auto-join preference.
  final bool? autoJoin;
  final Future<void> Function() open;
  final Future<bool> Function()? remove;
  ChatRef get ref => ChatRef(accountId: account.id, conversationId: roomId);
}

class ContactRequest {
  const ContactRequest(this.account, this.userId, this.outgoing, this.askedAt);
  final Account account;
  final String userId;
  final bool outgoing;
  final DateTime askedAt;
}

enum InvitationKind { direct, group, space }

class GroupInvitation {
  const GroupInvitation(
    this.account,
    this.roomId,
    this.sender,
    this.invitedAt, {
    this.suggestedNick,
    this.displayName,
    this.kind = InvitationKind.group,
  });
  final Account account;
  final String roomId;
  final String sender;
  final DateTime invitedAt;
  final String? suggestedNick;
  final String? displayName;
  final InvitationKind kind;
}

/// A partial failure must not abort subsequent invitations or room creation.
class InviteFailure {
  const InviteFailure(this.reason);
  final Object? reason;
}

Future<InviteFailure?> inviteRoomMembers(
  Iterable<String> targets,
  Future<bool> Function(String) invite,
) async {
  InviteFailure? failure;
  for (final target in targets) {
    final address = target.trim();
    if (address.isEmpty) continue;
    try {
      if (!await invite(address)) failure ??= const InviteFailure(null);
    } catch (error) {
      if (failure?.reason == null) failure = InviteFailure(error);
    }
  }
  return failure;
}

class AcceptInviteResult {
  const AcceptInviteResult.joined(this.chatKey) : reason = null;
  const AcceptInviteResult.failed([this.reason]) : chatKey = null;
  final String? chatKey;
  final Object? reason;
}

/// Watches contacts, bookmarks, invitations and contact requests.
abstract interface class ContactService {
  Stream<List<AccountContact>> watchContacts();
  Stream<List<AccountBookmark>> watchBookmarks();
  Stream<List<ContactRequest>> watchRequests();
  Stream<List<GroupInvitation>> watchInvitations();

  /// Opens the conversation for [row] and returns its account-scoped route key.
  Future<String?> openContact(AccountContact row);

  /// Resolves [raw] as a user or room address for the selected protocol.
  ///
  /// A room may require a separate join step before a chat key is available.
  Future<OpenChatResult> startChat(String raw);
  Future<void> declineInvite(GroupInvitation invite);

  /// Attempts to join the invited room using [nick] where required.
  Future<AcceptInviteResult> acceptInvite(
    GroupInvitation invite, {
    required String nick,
  });
}

/// Outcome of opening a chat from the roster bar.
class OpenChatResult {
  const OpenChatResult({
    this.chatKey,
    this.invalidAddress = false,
    this.contactAdded,
    this.isRoom = false,
    this.roomId,
  });

  final String? chatKey;
  final bool invalidAddress;

  /// Null when offline / no roster attempt; otherwise roster add success.
  final bool? contactAdded;

  /// Address is a MUC / channel — never add as a roster contact (Conversations
  /// `findOrCreateConversation(..., muc=true)`).
  final bool isRoom;

  /// Bare room JID when [isRoom]; caller should open the join sheet.
  final String? roomId;
}
