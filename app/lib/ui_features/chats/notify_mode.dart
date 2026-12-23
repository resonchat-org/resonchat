// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';

/// Icon for the current [ChatNotifyMode] (list row / settings tile).
IconData notifyModeIcon(ChatNotifyMode mode) => switch (mode) {
  ChatNotifyMode.never => Icons.notifications_off,
  ChatNotifyMode.highlights => Icons.notifications_paused,
  ChatNotifyMode.all => Icons.notifications_none,
};

/// Localized label for [mode].
String notifyModeLabel(AppLocalizations l10n, ChatNotifyMode mode) =>
    switch (mode) {
      ChatNotifyMode.all => l10n.notifyAllMessages,
      ChatNotifyMode.highlights => l10n.notifyOnlyWhenHighlighted,
      ChatNotifyMode.never => l10n.notifyNever,
    };

Future<ChatNotifyMode?> pickNotifyMode(
  BuildContext context,
  ChatNotifyMode current, {
  List<ChatNotifyMode> options = ChatNotifyMode.values,
}) => pickOption(
  context,
  title: context.l10n.notificationSettings,
  current: current,
  options: options,
  label: (mode) => notifyModeLabel(context.l10n, mode),
  leading: (mode) => Icon(notifyModeIcon(mode)),
);
