// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Sliding account filter panel shared by Chats / Contacts / Groups.
// Display-only: chooses which account’s rows the list shows.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';

/// Keep the drawer within its list, including when the list is a side pane.
class AccountFilterOverlay extends StatefulWidget {
  const AccountFilterOverlay({
    super.key,
    required this.accounts,
    required this.selectedAccountId,
    required this.onSelected,
    required this.builder,
  });

  final List<StoredAccount> accounts;
  final String? selectedAccountId;
  final ValueChanged<String?> onSelected;
  final Widget Function(Widget menuButton) builder;

  @override
  State<AccountFilterOverlay> createState() => _AccountFilterOverlayState();
}

class _AccountFilterOverlayState extends State<AccountFilterOverlay>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: kMotionBase,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = motionDuration(context, kMotionBase);
  }

  void _open() {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  void _close() {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.value = 0;
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.selectedAccountId != null;
    final button = IconButton.filledTonal(
      tooltip: context.l10n.accounts,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(44),
        padding: const EdgeInsets.all(8),
        backgroundColor: selected
            ? scheme.secondaryContainer
            : scheme.surfaceContainerHighest,
        foregroundColor: selected
            ? scheme.onSecondaryContainer
            : scheme.onSurfaceVariant,
      ),
      icon: const Icon(Icons.menu, size: 20),
      onPressed: _open,
    );
    return ClipRect(
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.builder(button),
        builder: (context, child) => Stack(
          children: [
            child!,
            if (!_controller.isDismissed) ...[
              Positioned.fill(
                child: GestureDetector(
                  onTap: _close,
                  behavior: HitTestBehavior.opaque,
                  child: ColoredBox(
                    color: scheme.scrim.withValues(
                      alpha: 0.42 * _controller.value,
                    ),
                  ),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SlideTransition(
                  position:
                      Tween<Offset>(
                        begin: const Offset(-1, 0),
                        end: Offset.zero,
                      ).animate(
                        CurvedAnimation(
                          parent: _controller,
                          curve: kMotionBaseCurve,
                          reverseCurve: kMotionBaseCurve.flipped,
                        ),
                      ),
                  child: _AccountDrawer(
                    accounts: widget.accounts,
                    selectedAccountId: widget.selectedAccountId,
                    onSelected: (id) {
                      widget.onSelected(id);
                      _close();
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AccountDrawer extends StatelessWidget {
  const _AccountDrawer({
    required this.accounts,
    required this.selectedAccountId,
    required this.onSelected,
  });

  final List<StoredAccount> accounts;
  final String? selectedAccountId;

  /// Called with the chosen account id (null = all). Caller closes the panel.
  final ValueChanged<String?> onSelected;

  static const double width = 280;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tg = context.appColors;
    final l10n = context.l10n;
    // Show disabled accounts too — filtering them out made the drawer look
    // empty after the only account was turned off (and clear-cache cannot
    // re-enable Secure Storage rows).
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 3,
      shadowColor: scheme.shadow.withValues(alpha: 0.22),
      borderRadius: const BorderRadiusDirectional.horizontal(
        end: Radius.circular(AppDimens.dialogRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        child: SizedBox(
          width: width,
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(
                  l10n.accounts,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              _AccountTile(
                title: l10n.filterAllAccounts,
                subtitle: null,
                accent: tg.accent,
                selected: selectedAccountId == null,
                onTap: () => onSelected(null),
              ),
              for (final a in accounts)
                _AccountTile(
                  title: a.label,
                  subtitle: a.enabled
                      ? a.userId
                      : '${a.userId}\n${l10n.accountDisabled}',
                  accent: a.enabled
                      ? accountAccent(a.userId)
                      : tg.textSecondary,
                  selected: selectedAccountId == a.id,
                  onTap: a.enabled ? () => onSelected(a.id) : null,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.selected,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final Color accent;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTile(
      enabled: onTap != null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: selected
            ? scheme.onSecondaryContainer.withValues(alpha: 0.14)
            : scheme.surfaceContainerHighest,
        child: Icon(
          selected ? Icons.check : Icons.person_outline,
          size: 18,
          color: selected ? scheme.onSecondaryContainer : accent,
        ),
      ),
      title: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? scheme.onSecondaryContainer : scheme.onSurface,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: selected
                    ? scheme.onSecondaryContainer.withValues(alpha: 0.75)
                    : scheme.onSurfaceVariant,
              ),
            ),
      selected: selected,
      selectedColor: scheme.onSecondaryContainer,
      selectedTileColor: scheme.secondaryContainer,
      onTap: onTap,
    );
  }
}
