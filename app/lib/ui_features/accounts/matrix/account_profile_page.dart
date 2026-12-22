// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/accounts/account_identity_editor.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_viewmodel.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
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
    Navigator.pop(context);
    widget.openChat(key);
  }

  @override
  Widget build(BuildContext context) {
    final online = session.client.isLogged();
    final identity = online
        ? ref.watch(matrixAccountProfileProvider(session)).value
        : null;
    return Scaffold(
      appBar: AppBar(title: Text(session.account.label)),
      body: ListView(
        children: [
          if (busy) const LinearProgressIndicator(),
          if (online)
            profileAvatar(identity?.avatar, publish: model.publishAvatar),
          Padding(
            padding: const EdgeInsets.all(20),
            child: AccountIdentityEditor(
              serverName: identity?.name,
              account: session.account,
              shareUri: matrixShareUri(session.account.userId),
              enabled: !busy && online,
            ),
          ),
          if (online) ..._account() else Text(l10n.matrixReconnect),
        ],
      ),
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
    yield MatrixSettingsTile(session);
  }
}
