// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chats-list filter strip under the search field.
// Messages / Unread segments. Filters only change what the list shows.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

/// Which conversations the chats list should show.
enum ChatsListScope {
  /// Every non-archived conversation (default).
  messages,

  /// Only rows with unreadCount or unreadMentions > 0.
  unread,
}

/// Messages / Unread chips below the shared search row.
class ChatsFilterBar extends StatelessWidget {
  const ChatsFilterBar({
    super.key,
    required this.scope,
    required this.onScopeChanged,
  });

  final ChatsListScope scope;
  final ValueChanged<ChatsListScope> onScopeChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final duration = motionDuration(context, kMotionBase);
    const shape = StadiumBorder();

    Widget segment(ChatsListScope value, String label) {
      final selected = scope == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: InkWell(
            customBorder: shape,
            onTap: () => onScopeChanged(value),
            child: Container(
              alignment: Alignment.center,
              constraints: const BoxConstraints(minHeight: 36, minWidth: 64),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: AnimatedDefaultTextStyle(
                duration: duration,
                curve: kMotionBaseCurve,
                style: (theme.textTheme.labelLarge ?? const TextStyle())
                    .copyWith(
                      color: selected
                          ? colors.onSecondaryContainer
                          : colors.onSurfaceVariant,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      );
    }

    // The two hit areas and the sliding fill use the same live half-width.
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.chatsHorizontalPadding,
      ).copyWith(bottom: 8),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: IntrinsicWidth(
          child: Material(
            color: colors.surfaceContainerHigh,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedAlign(
                    duration: duration,
                    curve: kMotionBaseCurve,
                    alignment: scope == ChatsListScope.messages
                        ? AlignmentDirectional.centerStart
                        : AlignmentDirectional.centerEnd,
                    child: FractionallySizedBox(
                      widthFactor: 0.5,
                      heightFactor: 1,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            shape: shape,
                            color: colors.secondaryContainer,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: Row(
                    children: [
                      segment(ChatsListScope.messages, l.messages),
                      segment(ChatsListScope.unread, l.unread),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
