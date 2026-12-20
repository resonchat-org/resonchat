// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui/chats/notify_mode.dart';

Future<ChatNotifyMode?> pickMatrixNotifyMode(BuildContext context) =>
    showModalBottomSheet<ChatNotifyMode>(
      context: context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final mode in ChatNotifyMode.values)
            ListTile(
              leading: Icon(notifyModeIcon(mode)),
              title: Text(notifyModeLabel(ctx.l10n, mode)),
              onTap: () => Navigator.pop(ctx, mode),
            ),
        ],
      ),
    );
