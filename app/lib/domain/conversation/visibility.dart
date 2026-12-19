// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Session handlers can run before Flutter mounts or while the app is hidden.
class ConversationVisibility {
  bool foreground = true;
  String? openChatKey;
}
