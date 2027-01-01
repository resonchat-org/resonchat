// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

/// Shared by room profiles and read receipts.
class MemberGridCell extends StatelessWidget {
  const MemberGridCell({
    super.key,
    required this.avatar,
    required this.name,
    this.self = false,
    this.onSelected,
  });

  static const width = 76.0;
  static const radius = 28.0;
  final Widget avatar;
  final String name;
  final bool self;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final select = self ? null : onSelected;
    return SizedBox(
      width: width,
      child: InkWell(
        onTap: select,
        onLongPress: select,
        onSecondaryTap: select,
        borderRadius: BorderRadius.circular(AppDimens.controlRadius),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              avatar,
              const SizedBox(height: 6),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontWeight: self ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
              if (self) Text(context.l10n.you, style: context.appText.time),
            ],
          ),
        ),
      ),
    );
  }
}
