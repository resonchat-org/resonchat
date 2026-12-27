// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_controls.dart';
import 'package:resonchat/ui_features/accounts/account_identity_editor.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_viewmodel.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
import 'package:resonchat/ui_features/profile/profile_scaffold.dart';
import 'package:resonchat/ui_features/room/create_group_sheet.dart';
import 'package:resonchat/ui_features/settings/matrix/account_settings_page.dart';

class MatrixAccountProfilePage extends ConsumerStatefulWidget {
  const MatrixAccountProfilePage(
    this.session, {
    super.key,
    required this.openChat,
  });
  final MatrixSession session;
  final void Function(String key) openChat;
  @override
  ConsumerState<MatrixAccountProfilePage> createState() =>
      _MatrixAccountProfilePageState();
}

class _MatrixAccountProfilePageState
    extends ConsumerState<MatrixAccountProfilePage>
    with MatrixProfileActions<MatrixAccountProfilePage> {
  @override
  MatrixSession get session => widget.session;

  MatrixAccountProfileViewModel get model =>
      ref.read(matrixAccountProfileProvider(session).notifier);
  void open(String key) {
    if (!mounted) return;
    DesktopWindows.finish(context);
    widget.openChat(key);
  }

  @override
  Widget build(BuildContext context) {
    final online = session.client.isLogged();
    final identity = online
        ? ref.watch(matrixAccountProfileProvider(session)).value
        : null;
    final desktop = DesktopWindows.isTaskRoot(context);
    return ProfileScaffold(
      title: session.account.label,
      busy: busy,
      sections: [
        PageSection.list(l10n.account, Icons.person_outline, [
          if (desktop) const SizedBox(height: 12),
          if (online)
            profileAvatar(
              MatrixAvatar(
                session,
                identity?.avatar,
                address: session.account.userId,
                title: session.account.label,
                radius: 48,
              ),
              publish: model.publishAvatar,
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: AccountIdentityEditor(
              serverName: identity?.name,
              account: session.account,
              shareUri: matrixShareUri(session.account.userId),
              enabled: !busy && online,
            ),
          ),
          if (!online) Text(l10n.matrixReconnect, textAlign: TextAlign.center),
        ], keepAlive: true),
        if (online || desktop)
          PageSection.list(l10n.actions, Icons.more_horiz, [
            if (online) ..._account(),
            if (desktop)
              DesktopAccountControls(session.account)
            else
              MatrixSettingsTile(session),
          ]),
        if (desktop)
          PageSection.pane(
            l10n.matrixSettings,
            Icons.settings_outlined,
            MatrixSettingsPage(session, embedded: true),
          ),
      ],
    );
  }

  Iterable<Widget> _account() sync* {
    yield prompt(l10n.matrixStartChat, (address) async {
      open(await model.startChat(address));
    }, hint: l10n.matrixAddressHint);
    yield action(l10n.matrixCreateGroup, () async {
      final room = await showCreatePrivateGroupSheet(
        context,
        accountId: session.account.id,
        fixedAccount: true,
      );
      if (room != null) open(room.key);
    });
  }
}
