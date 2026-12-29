// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';

class ManualJoinIndicator extends StatelessWidget {
  const ManualJoinIndicator({super.key});

  @override
  Widget build(BuildContext context) => Tooltip(
    message: context.l10n.bookmarkAutoJoinOff,
    child: Icon(
      Icons.no_meeting_room_outlined,
      size: 16,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}
