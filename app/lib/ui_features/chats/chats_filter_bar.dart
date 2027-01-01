// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chats-list filter strip under the search field.
// Messages / Unread segments. Filters only change what the list shows.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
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
  Widget build(BuildContext context) => WorkspaceFilterBar<ChatsListScope>(
    scope: scope,
    onScopeChanged: onScopeChanged,
    first: (ChatsListScope.messages, context.l10n.messages),
    second: (ChatsListScope.unread, context.l10n.unread),
  );
}

/// Shared two-way switch below the workspace account and search row.
class WorkspaceFilterBar<T> extends StatelessWidget {
  const WorkspaceFilterBar({
    super.key,
    required this.scope,
    required this.onScopeChanged,
    required this.first,
    required this.second,
  });

  final T scope;
  final ValueChanged<T> onScopeChanged;
  final (T, String) first, second;

  static const _minWidth = 64.0;
  static const _padding = 10.0;
  static const _indicatorInset = 3.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labelStyle = theme.textTheme.labelLarge ?? const TextStyle();
    final desktop = AppLayout.isDesktop;
    final duration = motionDuration(context, kMotionBase);
    const shape = StadiumBorder();

    Widget sizeBar(Widget bar) {
      if (!desktop) return IntrinsicWidth(child: bar);

      // Keep the chat width unless a blog label would exceed the indicator.
      // Measure both lines at the selected weight so switching never resizes it.
      final l = context.l10n;
      final style = labelStyle.copyWith(fontWeight: FontWeight.w600);
      double labelWidth(String a, String b) => TextPainter.computeWidth(
        text: TextSpan(text: '$a\n$b', style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.localeOf(context),
      );
      final chat = labelWidth(l.messages, l.unread) + 2 * _padding;
      final blog =
          labelWidth(l.blogPosts, l.followSuggestions) + 2 * _indicatorInset;
      final width = (chat > blog ? chat : blog).clamp(
        _minWidth,
        double.infinity,
      );
      return SizedBox(width: 2 * width.ceilToDouble(), child: bar);
    }

    Widget segment(T value, String label) {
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
              constraints: const BoxConstraints(
                minHeight: 36,
                minWidth: _minWidth,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: desktop ? _indicatorInset : _padding,
                vertical: 6,
              ),
              child: AnimatedDefaultTextStyle(
                duration: duration,
                curve: kMotionBaseCurve,
                style: labelStyle.copyWith(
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
        child: sizeBar(
          Material(
            color: colors.surfaceContainerHigh,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedAlign(
                    duration: duration,
                    curve: kMotionBaseCurve,
                    alignment: scope == first.$1
                        ? AlignmentDirectional.centerStart
                        : AlignmentDirectional.centerEnd,
                    child: FractionallySizedBox(
                      widthFactor: 0.5,
                      heightFactor: 1,
                      child: Padding(
                        padding: const EdgeInsets.all(_indicatorInset),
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
                      segment(first.$1, first.$2),
                      segment(second.$1, second.$2),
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
