// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/matrix_link.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/contacts/matrix/block_dialog.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
import 'package:resonchat/ui_features/security/matrix/verification_page.dart';
import 'package:resonchat/ui_features/settings/matrix/account_settings_viewmodel.dart';
import 'package:resonchat/ui_features/settings/matrix/security_panel.dart';

class MatrixSettingsTile extends StatelessWidget {
  const MatrixSettingsTile(this.session, {super.key});
  final MatrixSession session;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.admin_panel_settings_outlined),
    title: Text(context.l10n.matrixSettings),
    subtitle: Text(context.l10n.matrixSettingsSummary),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => AppNavigator.of(context).openTaskForResult<void>(
      DesktopTask.matrixSettings,
      (_) => MatrixSettingsPage(session),
    ),
  );
}

class MatrixSettingsPage extends ConsumerStatefulWidget {
  const MatrixSettingsPage(this.session, {super.key, this.embedded = false});
  final bool embedded;
  final MatrixSession session;
  @override
  ConsumerState<MatrixSettingsPage> createState() => _MatrixSettingsPageState();
}

class _MatrixSettingsPageState extends ConsumerState<MatrixSettingsPage>
    with MatrixProfileActions<MatrixSettingsPage> {
  @override
  MatrixSession get session => widget.session;
  MatrixSettingsViewModel get model =>
      ref.read(matrixSettingsProvider(session).notifier);

  @override
  Widget build(BuildContext context) {
    final active =
        ref.watch(accountSessionProvider(session.account.id)) == session &&
        session.client.isLogged();
    return Scaffold(
      appBar: widget.embedded || DesktopWindows.isTaskRoot(context)
          ? null
          : AppBar(title: Text(l10n.matrixSettings)),
      body: ExpressiveBackdrop(
        standalone: true,
        child: ListView(
          padding: const EdgeInsets.only(top: 4, bottom: 32),
          children: [
            if (busy) const LinearProgressIndicator(),
            ExpressiveGroup(
              children: [
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: SelectableText(session.account.userId),
                ),
                if (active)
                  ..._settings(ref.watch(matrixSettingsProvider(session)))
                else
                  ListTile(title: Text(l10n.matrixReconnect)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Iterable<Widget> _settings(AsyncValue<String?> device) sync* {
    final deviceName = device.value;
    if (model.homeserver case final host?) {
      yield ListTile(
        title: Text(l10n.matrixHomeserver),
        subtitle: SelectableText(host),
      );
    }
    yield ExpansionTile(
      key: const PageStorageKey('blocked-contacts'),
      title: Text(l10n.blockedContacts),
      subtitle: Text(l10n.blockedContactsSummary),
      children: [
        prompt(l10n.addBlockedContact, (id) async {
          if (!session.blocks.contains(id)) {
            await changeMatrixBlock(context, session, id);
          }
        }, hint: l10n.matrixIdHint),
        for (final id in session.blocks.users)
          action(
            l10n.unblockContact(id),
            () => changeMatrixBlock(context, session, id),
          ),
      ],
    );
    yield const SizedBox(height: 12);
    yield ListTile(
      title: Text(l10n.matrixCurrentDevice),
      subtitle: SelectableText(
        [
          if (deviceName != null && deviceName.isNotEmpty) deviceName,
          model.deviceId,
        ].join('\n'),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.edit_outlined),
        tooltip: l10n.deviceName,
        onPressed: busy || device.isLoading || model.deviceId.isEmpty
            ? null
            : () => run(() async {
                final name = await showTextInputDialog(
                  context,
                  l10n.deviceName,
                  initialValue: deviceName,
                  submit: l10n.save,
                );
                if (name != null && mounted) await model.rename(name);
              }),
      ),
    );
    yield prompt(
      l10n.openMatrixLink,
      (raw) => openMatrixLink(context, parseMatrixLink(raw), account: session),
      hint: 'https://matrix.to/#/…',
    );
    yield MatrixSecurityPanel(session, key: ValueKey(session));
    for (final v in session.pendingVerifications) {
      yield action(
        l10n.matrixVerifyDevice(v.userId),
        () => showMatrixVerification(context, session, v),
      );
    }
    for (final device in model.otherDevices) {
      yield action(l10n.matrixVerifyDevice(device.deviceId!), () async {
        final request = await model.verify(device);
        if (mounted) await showMatrixVerification(context, session, request);
      });
    }
  }
}
