// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/overlays/text_input_dialog.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_devices_viewmodel.dart';
import 'package:resonchat/ui_features/accounts/matrix/security_panel.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';
import 'package:resonchat/ui_features/security/matrix/verification_page.dart';

class MatrixAccountDevices extends ConsumerStatefulWidget {
  const MatrixAccountDevices(this.session, {super.key});
  final MatrixSession session;
  @override
  ConsumerState<MatrixAccountDevices> createState() =>
      _MatrixAccountDevicesState();
}

class _MatrixAccountDevicesState extends ConsumerState<MatrixAccountDevices>
    with MatrixProfileActions<MatrixAccountDevices> {
  @override
  MatrixSession get session => widget.session;
  MatrixAccountDevicesViewModel get model =>
      ref.read(matrixAccountDevicesProvider(session).notifier);

  @override
  Widget build(BuildContext context) => ExpressiveGroup(
    children: [
      if (busy) const LinearProgressIndicator(),
      ..._devices(ref.watch(matrixAccountDevicesProvider(session))),
    ],
  );

  Iterable<Widget> _devices(AsyncValue<String?> device) sync* {
    final deviceName = device.value;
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
    yield MatrixSecurityPanel.sessions(session, key: ObjectKey(session));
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
