// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Account filter shared by Chats / Contacts / Groups.
// Display-only: chooses which account’s rows the list shows.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/accounts/desktop_account_menu.dart';

class AccountFilterOverlay extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = selectedAccountId != null;
    Widget button(VoidCallback onPressed) => IconButton.filledTonal(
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
      icon: Badge(
        isLabelVisible: selected,
        padding: EdgeInsets.zero,
        backgroundColor: Colors.transparent,
        label: selectedAccountId == null
            ? null
            : AccountDot(selectedAccountId!),
        child: const Icon(Icons.menu, size: 20),
      ),
      onPressed: onPressed,
    );
    if (AppLayout.isDesktop) {
      return builder(
        DesktopAccountMenu(
          accounts: accounts,
          selectedAccountId: selectedAccountId,
          onAccount: (account) => onSelected(account.id),
          onAll: () => onSelected(null),
          builder: (context, controller, _) => button(
            controller.isOpen ? controller.close : () => controller.open(),
          ),
        ),
      );
    }
    return _MobileAccountFilter(
      content: (open) => builder(button(open)),
      drawer: (close) => _AccountDrawer(
        accounts: accounts,
        selectedAccountId: selectedAccountId,
        onSelected: (id) {
          close();
          onSelected(id);
        },
      ),
    );
  }
}

/// The drawer belongs to the list, but paints above the whole mobile shell.
class _MobileAccountFilter extends StatefulWidget {
  const _MobileAccountFilter({required this.content, required this.drawer});

  final Widget Function(VoidCallback open) content;
  final Widget Function(VoidCallback close) drawer;

  @override
  State<_MobileAccountFilter> createState() => _MobileAccountFilterState();
}

class _MobileAccountFilterState extends State<_MobileAccountFilter>
    with SingleTickerProviderStateMixin {
  final _portal = OverlayPortalController();
  LocalHistoryEntry? _history;
  late final _controller = AnimationController(vsync: this);
  late final _curve = CurvedAnimation(
    parent: _controller,
    curve: kMotionBaseCurve,
    reverseCurve: kMotionBaseCurve.flipped,
  );
  late final _position = Tween<Offset>(
    begin: const Offset(-1, 0),
    end: Offset.zero,
  ).animate(_curve);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = motionDuration(context, kMotionBase);
  }

  void _open() {
    if (_portal.isShowing) return;
    final history = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () async {
        _history = null;
        await _controller.reverse();
        if (mounted) _portal.hide();
      },
    );
    _history = history;
    ModalRoute.of(context)!.addLocalHistoryEntry(history);
    _portal.show();
    _controller.forward();
  }

  void _close() => _history?.remove();

  @override
  void dispose() {
    _close();
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  Widget _buildOverlay(BuildContext context) {
    // The shell overlay also sits above any routes pushed over this list.
    if (ModalRoute.isCurrentOf(context) != true) return const SizedBox.shrink();
    final scrim = Theme.of(context).colorScheme.scrim.withValues(alpha: 0.42);
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedModalBarrier(
          color: ColorTween(end: scrim).animate(_controller),
          semanticsLabel: MaterialLocalizations.of(context)
              .modalBarrierDismissLabel,
          onDismiss: _close,
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SlideTransition(
            position: _position,
            textDirection: Directionality.of(context),
            child: FocusScope(autofocus: true, child: widget.drawer(_close)),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayLocation: OverlayChildLocation.rootOverlay,
    overlayChildBuilder: _buildOverlay,
    child: widget.content(_open),
  );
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
                accountId: null,
                selected: selectedAccountId == null,
                onTap: () => onSelected(null),
              ),
              for (final a in accounts)
                _AccountTile(
                  title: a.label,
                  subtitle: a.label == a.userId ? null : a.userId,
                  accountId: a.id,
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
    required this.accountId,
    required this.selected,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final String? accountId;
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
          selected
              ? Icons.check
              : accountId == null
              ? Icons.people_outline
              : Icons.person_outline,
          size: 18,
          color: selected
              ? scheme.onSecondaryContainer
              : scheme.onSurfaceVariant,
        ),
      ),
      trailing: accountId == null ? null : AccountDot(accountId!),
      title: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? scheme.onSecondaryContainer : scheme.onSurface,
        ),
      ),
      subtitle: subtitle == null && onTap != null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: selected
                          ? scheme.onSecondaryContainer.withValues(alpha: 0.75)
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                if (onTap == null) StatusLabel(context.l10n.accountDisabled),
              ],
            ),
      selected: selected,
      selectedColor: scheme.onSecondaryContainer,
      selectedTileColor: scheme.secondaryContainer,
      onTap: onTap,
    );
  }
}
