// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_controls.dart';
import 'package:resonchat/ui_features/accounts/account_identity_editor.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_devices.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_viewmodel.dart';
import 'package:resonchat/ui_features/accounts/matrix/security_panel.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/contacts/blocked_contacts_page.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
import 'package:resonchat/ui_features/profile/profile_scaffold.dart';

class MatrixAccountProfilePage extends ConsumerWidget {
  const MatrixAccountProfilePage({super.key, required this.accountId});
  final String accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final account = ref.watch(
      accountHubProvider.select(
        (hub) => hub.accounts.where((a) => a.id == accountId).firstOrNull,
      ),
    );
    if (account == null) {
      return ExpressiveScaffold(
        title: l.editProfile,
        body: ExpressiveEmptyState(
          icon: Icons.person_off_outlined,
          title: l.noAccountsYet,
        ),
      );
    }
    final owner = ref.watch(accountSessionProvider(accountId));
    final active =
        owner is MatrixSession &&
            ref.watch(accountHubProvider.select((_) => owner.client.isLogged()))
        ? owner
        : null;
    final desktop = DesktopWindows.isTaskRoot(context);
    return ProfileScaffold(
      title: l.editProfile,
      sections: [
        PageSection.list(l.account, Icons.person_outline, [
          if (active != null)
            _Identity(active, key: ValueKey(('identity', active)))
          else ...[
            AccountIdentityCard(
              account: account,
              avatar: InitialAvatar(
                title: account.label,
                address: account.userId,
                radius: 48,
              ),
              shareUri: matrixShareUri(account.userId),
              enabled: false,
            ),
            ListTile(
              title: Text(
                account.enabled ? l.matrixReconnect : l.accountDisabled,
              ),
            ),
          ],
          if (active?.client.homeserver case final host?)
            ExpressiveGroup(
              children: [
                ListTile(
                  leading: const ExpressiveIconBadge(icon: Icons.dns_outlined),
                  title: Text(l.matrixHomeserver),
                  subtitle: SelectableText(host.toString()),
                ),
              ],
            ),
        ], keepAlive: true),
        if (active != null || desktop)
          PageSection.list(l.actions, Icons.more_horiz, [
            if (!desktop) ExpressiveSectionLabel(l.actions),
            if (active != null)
              ExpressiveGroup(
                children: [
                  BlockedContactsTile(accountId: accountId, enabled: true),
                ],
              ),
            if (desktop) DesktopAccountControls(account),
          ]),
        if (active != null) ...[
          PageSection.list(l.encryption, Icons.lock_outline, [
            if (!desktop)
              ExpressiveSectionLabel(l.encryption, icon: Icons.lock_outline),
            ExpressiveGroup(
              children: [
                MatrixSecurityPanel.recovery(active, key: ObjectKey(active)),
              ],
            ),
          ]),
          PageSection.list(l.devices, Icons.devices_other, [
            if (!desktop)
              ExpressiveSectionLabel(l.devices, icon: Icons.devices_other),
            MatrixAccountDevices(active, key: ObjectKey(active)),
          ]),
        ],
      ],
    );
  }
}

class _Identity extends ConsumerStatefulWidget {
  const _Identity(this.session, {super.key});
  final MatrixSession session;
  @override
  ConsumerState<_Identity> createState() => _IdentityState();
}

class _IdentityState extends ConsumerState<_Identity>
    with MatrixProfileActions<_Identity> {
  @override
  MatrixSession get session => widget.session;

  @override
  Widget build(BuildContext context) {
    final provider = matrixAccountProfileProvider(session);
    final identity = ref.watch(provider).value;
    final account = session.account;
    return AccountIdentityCard(
      account: account,
      avatar: profileAvatar(
        MatrixAvatar(
          session,
          identity?.avatar,
          address: account.userId,
          title: account.label,
          radius: 48,
        ),
        publish: ref.read(provider.notifier).publishAvatar,
      ),
      shareUri: matrixShareUri(account.userId),
      serverName: identity?.name,
      enabled: !busy,
    );
  }
}
