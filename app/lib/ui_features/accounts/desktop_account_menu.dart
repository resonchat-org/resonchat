// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/ui_core/windows/anchored_panel.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';

Widget accountMenuAvatar(StoredAccount account, {double radius = 16}) =>
    ContactAvatar(
      accountId: account.id,
      jid: account.userId,
      title: account.label,
      radius: radius,
    );

class DesktopAccountMenu extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final l = context.l10n;
    final filtering = onAll != null;
    // Keep space for the tip inside each button so ink reaches the menu outline.
    const itemStyle = ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.fromLTRB(23, 6, 16, 6)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder()),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return MenuAnchor(
      clipBehavior: Clip.antiAlias,
      consumeOutsideTap: true,
      style: MenuStyle(
        alignment: Alignment.topRight,
        minimumSize: const WidgetStatePropertyAll(Size(288, 0)),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shape: const WidgetStatePropertyAll(RailBubbleBorder(tipOffset: 22)),
        side: WidgetStatePropertyAll(
          BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        backgroundColor: WidgetStatePropertyAll(
          Theme.of(context).colorScheme.surfaceContainerHigh,
        ),
        elevation: const WidgetStatePropertyAll(5),
      ),
      alignmentOffset: const Offset(5, 0),
      menuChildren: [
        if (onAll != null)
          MenuItemButton(
            requestFocusOnHover: false,
            style: itemStyle,
            leadingIcon: const SizedBox(
              width: 38,
              child: Icon(Icons.people_outline),
            ),
            trailingIcon: selectedAccountId == null
                ? const Icon(Icons.check)
                : null,
            onPressed: onAll,
            child: Text(l.filterAllAccounts),
          ),
        for (final account in accounts)
          MenuItemButton(
            requestFocusOnHover: false,
            style: itemStyle,
            leadingIcon: accountMenuAvatar(account, radius: 19),
            trailingIcon: filtering && selectedAccountId == account.id
                ? const Icon(Icons.check)
                : null,
            onPressed: filtering && !account.enabled
                ? null
                : () => onAccount(account),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 250),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    account.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (!account.enabled || account.label != account.userId)
                    Text(
                      account.enabled
                          ? account.userId
                          : '${l.accountDisabled} · ${account.userId}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ),
        if (onAdd != null)
          MenuItemButton(
            requestFocusOnHover: false,
            style: itemStyle,
            leadingIcon: const SizedBox(
              width: 38,
              child: Icon(Icons.person_add_alt_1),
            ),
            onPressed: onAdd,
            child: Text(l.addAccount),
          ),
      ],
      builder: builder,
    );
  }
}
