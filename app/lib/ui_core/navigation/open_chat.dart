// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Single entry point for opening a conversation: resolve spaces before selecting a chat.

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_features/spaces/matrix/spaces_page.dart';

/// Opens [chatKey] ([ChatRef.key]).
///
/// All layouts use the same API. Optional [focusMessageAnchor]
/// scrolls to that message after open (search hit, group forward origin, …).
///
/// Returns the lifetime of a newly pushed mobile chat route, or null if no
/// route was pushed. A split list can select another chat within that route.
Future<void>? openChat(
  BuildContext context,
  String chatKey, {
  String? focusMessageAnchor,
  String? threadId,
  bool lockThread = false,
  ValueChanged<OpenChatArgs>? onSelect,
}) {
  final ref = ChatRef.tryParse(chatKey);
  if (ref == null) return null;
  // A notification or search result can outlive the account it came from.
  final session = accountHub.session(ref.accountId);
  if (session == null) return null;
  if (session is MatrixSession &&
      session.room(ref.conversationId)?.isSpace == true) {
    showMatrixSpaces(context, session, ref.conversationId);
    return null;
  }
  final trimmed = focusMessageAnchor?.trim();
  final focus = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  final thread = threadId?.trim();
  final args = OpenChatArgs(
    chatKey,
    focusMessageAnchor: focus,
    threadId: (thread == null || thread.isEmpty) ? null : thread,
    lockThread: lockThread && thread != null && thread.isNotEmpty,
  );

  if (onSelect != null) {
    onSelect(args);
    return null;
  }
  return AppNavigator(Navigator.of(context, rootNavigator: true))
      .openConversation(args);
}

/// Clears the column-mode selection (embedded chat "close").
void clearSelectedChat(BuildContext context) {
  final container = ProviderScope.containerOf(context);
  container.read(selectedChatArgsProvider.notifier).state = null;
}
