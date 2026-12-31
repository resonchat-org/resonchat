// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/ui_core/overlays/anchored_panel.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';

Widget accountMenuAvatar(StoredAccount account, {double radius = 16}) =>
    ContactAvatar(
      accountId: account.id,
      jid: account.userId,
      title: account.label,
      radius: radius,
    );

class DesktopAccountMenu extends StatefulWidget {
  const DesktopAccountMenu({
    super.key,
    required this.accounts,
    required this.onAccount,
    required this.builder,
    this.selectedAccountId,
    this.onAll,
    this.onAdd,
  }) : assert((onAll == null) != (onAdd == null));

  final List<StoredAccount> accounts;
  final ValueChanged<StoredAccount> onAccount;
  final String? selectedAccountId;
  final VoidCallback? onAll;
  final VoidCallback? onAdd;
  final MenuAnchorChildBuilder builder;

  @override
  State<DesktopAccountMenu> createState() => _DesktopAccountMenuState();
}

class _DesktopAccountMenuState extends State<DesktopAccountMenu>
    with SingleTickerProviderStateMixin {
  static const _minWidth = 288.0;
  final _menu = MenuController();
  final _menuFocus = FocusScopeNode(
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  late final _animation = AnimationController(vsync: this);
  VoidCallback? _selection;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animation
      ..duration = motionDuration(context, desktopMenuShowDuration)
      ..reverseDuration = motionDuration(context, desktopMenuHideDuration);
  }

  @override
  void dispose() {
    _menuFocus.dispose();
    _animation.dispose();
    super.dispose();
  }

  void _open() {
    _animation.forward();
    // With no row focused, Down starts at the first item and Up at the last.
    FocusScope.of(context, createDependency: false).requestFocus(_menuFocus);
  }

  void _select(VoidCallback action) {
    if (!mounted || !_animation.isForwardOrCompleted) return;
    _selection = action;
    _menu.close();
  }

  void _close(VoidCallback hide) {
    if (!_animation.isForwardOrCompleted) return;
    setState(() {
      _animation.reverse().whenComplete(() {
        hide();
        // Opening a task pauses the workspace's tickers, including this one.
        final action = _selection;
        _selection = null;
        action?.call();
      });
    });
  }

  @override
  Widget build(BuildContext context) => RawMenuAnchor(
    controller: _menu,
    builder: widget.builder,
    consumeOutsideTaps: true,
    onOpen: _open,
    onCloseRequested: _close,
    overlayBuilder: _overlay,
  );

  Widget _overlay(BuildContext context, RawMenuOverlayInfo info) {
    final closing = !_animation.isForwardOrCompleted;
    return AnchoredPanel(
      anchor: info.anchorRect,
      animation: _animation,
      preferSide: true,
      preferBelow: true,
      gap: 5,
      width: _minWidth,
      sizeToChild: true,
      card: false,
      revealBuilder: (_, alignment, child) => PanelMenuReveal(
        animation: _animation,
        desktop: true,
        alignment: alignment,
        shadow: false,
        child: child,
      ),
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _menu.close(),
        consumeOutsideTaps: true,
        child: FocusScope(
          node: _menuFocus,
          descendantsAreFocusable: !closing,
          child: IgnorePointer(
            ignoring: closing,
            child: _panel(context, info.anchorRect),
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context, Rect anchor) {
    return MenuBubble(
      edge: AxisDirection.left,
      tipOffset: anchor.height / 2,
      child: SingleChildScrollView(
        primary: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: _minWidth),
          child: IntrinsicWidth(child: _items(context)),
        ),
      ),
    );
  }

  Widget _items(BuildContext context) {
    final l = context.l10n;
    final filtering = widget.onAll != null;
    // Keep space for the tip inside each button so ink reaches the menu outline.
    const itemStyle = ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.fromLTRB(23, 6, 16, 6)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder()),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onAll case final onAll?)
          MenuItemButton(
            overflowAxis: Axis.vertical,
            requestFocusOnHover: false,
            style: itemStyle,
            leadingIcon: const SizedBox(
              width: 38,
              child: Icon(Icons.people_outline),
            ),
            trailingIcon: widget.selectedAccountId == null
                ? const Icon(Icons.check)
                : null,
            onPressed: () => _select(onAll),
            child: Text(l.filterAllAccounts),
          ),
        for (final account in widget.accounts)
          MenuItemButton(
            overflowAxis: Axis.vertical,
            requestFocusOnHover: false,
            style: itemStyle,
            leadingIcon: accountMenuAvatar(account, radius: 19),
            trailingIcon: filtering && widget.selectedAccountId == account.id
                ? const Icon(Icons.check)
                : null,
            onPressed: filtering && !account.enabled
                ? null
                : () => _select(() => widget.onAccount(account)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 250),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AccountDot(account.id),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          account.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (account.label != account.userId)
                    Text(
                      account.userId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (!account.enabled) StatusLabel(l.accountDisabled),
                ],
              ),
            ),
          ),
        if (widget.onAdd case final onAdd?)
          MenuItemButton(
            overflowAxis: Axis.vertical,
            requestFocusOnHover: false,
            style: itemStyle,
            leadingIcon: const SizedBox(
              width: 38,
              child: Icon(Icons.person_add_alt_1),
            ),
            onPressed: () => _select(onAdd),
            child: Text(l.addAccount),
          ),
      ],
    );
  }
}
