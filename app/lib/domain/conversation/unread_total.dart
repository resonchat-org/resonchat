// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Total badge count on the Chats tab. Muted/highlights-only conversations are
// excluded: their count still lives on the row, but a global badge is a
// promise to interrupt and silencing declined that promise.

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';

int totalUnreadOf(Iterable<AccountChat> chats) {
  var total = 0;
  for (final entry in chats) {
    if (entry.chat.notifyMode.isSilenced) continue;
    if (entry.chat.unreadCount > 0) total += entry.chat.unreadCount;
  }
  return total;
}
