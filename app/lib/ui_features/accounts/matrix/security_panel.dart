// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/account_security.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';

class MatrixSecurityPanel extends ConsumerStatefulWidget {
  const MatrixSecurityPanel.sessions(this.session, {super.key})
    : _sessions = true;
  const MatrixSecurityPanel.recovery(this.session, {super.key})
    : _sessions = false;
  final bool _sessions;
  final MatrixSession session;
  @override
  ConsumerState<MatrixSecurityPanel> createState() =>
      _MatrixSecurityPanelState();
}

class _MatrixSecurityPanelState extends ConsumerState<MatrixSecurityPanel>
    with MatrixProfileActions<MatrixSecurityPanel> {
  @override
  MatrixSession get session => widget.session;
  late final service = MatrixAccountSecurity(session.client);
  Future<List<mx.Device>>? devices;
  Future<RecoveryState>? recovery;
  Future<String?> password() async => mounted
      ? showTextInputDialog(context, l10n.currentPassword, secret: true)
      : null;
  Future<bool> confirm(String title, String body) => showConfirmationDialog(
    context,
    title: title,
    body: body,
    destructive: true,
  );

  Future<void> _setup(bool reset) async {
    if (reset && !await confirm(l10n.recoveryReset, l10n.recoveryWarning)) {
      return;
    }
    if (!mounted) return;
    final key = await service.authenticated(
      () => service.setup(reset: reset),
      password,
    );
    if (!mounted) return;
    await showAdaptiveForm<void>(
      size: FormSize.large,
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AdaptiveDialog(
          title: Text(l10n.matrixRecovery),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.recoverySave),
              const SizedBox(height: 16),
              SelectableText(
                key,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.recoverySaved),
            ),
          ],
        ),
      ),
    );
    await session.client.database.markInboundGroupSessionsAsNeedingUpload();
    session.refresh();
    if (mounted) setState(() => recovery = service.status());
  }

  Widget _panel<T>(
    String title,
    Future<T>? future,
    void Function() refresh,
    List<Widget> Function(T) content,
  ) => ExpansionTile(
    key: PageStorageKey(title),
    title: Text(title),
    onExpansionChanged: (open) {
      if (open && !busy) setState(refresh);
    },
    children: [
      if (future != null)
        FutureBuilder<T>(
          future: future,
          builder: (_, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (!snapshot.hasData) {
              return action(l10n.retry, () async => setState(refresh));
            }
            return Column(children: content(snapshot.requireData));
          },
        ),
    ],
  );

  // Expansion must not outlive the device and recovery requests it reveals.
  final _storage = PageStorageBucket();

  @override
  Widget build(BuildContext _) =>
      PageStorage(bucket: _storage, child: _panels());

  Widget _panels() => PopScope(
    canPop: !busy,
    child: Column(
      children: [
        if (busy) const LinearProgressIndicator(),
        if (widget._sessions)
          _panel(
            l10n.matrixSessions,
            devices,
            () => devices = service.devices(),
            (list) => [
              if (list.isEmpty) ListTile(title: Text(l10n.noOtherOwnDevices)),
              for (final device in list)
                ListTile(
                  title: Text(device.displayName ?? device.deviceId),
                  subtitle: SelectableText(
                    [
                      device.deviceId,
                      ?device.lastSeenIp,
                      if (device.lastSeenTs case final ts?)
                        DateTime.fromMillisecondsSinceEpoch(ts)
                            .toString()
                            .split('.')
                            .first,
                    ].join('\n'),
                  ),
                  trailing: IconButton(
                    tooltip: l10n.sessionLogout,
                    icon: const Icon(Icons.logout),
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            if (!await confirm(
                                  l10n.sessionLogout,
                                  '${device.displayName ?? ''}\n${device.deviceId}',
                                ) ||
                                !mounted) {
                              return;
                            }
                            await service.authenticated(
                              () => service.revoke(device.deviceId),
                              password,
                            );
                            if (mounted) {
                              setState(() => devices = service.devices());
                            }
                          }),
                  ),
                ),
            ],
          ),
        if (!widget._sessions)
          _panel(
            l10n.matrixRecovery,
            recovery,
            () => recovery = service.status(),
            (state) {
              final exists = service.exists(state);
              return [
                ListTile(
                  title: Text(
                    state.connected
                        ? l10n.recoveryConnected
                        : exists
                        ? l10n.recoveryLocked
                        : l10n.recoveryMissing,
                  ),
                ),
                for (final check in [
                  (l10n.backupKeys, state.keyBackupEnabled),
                  (l10n.signingKeys, state.crossSigningEnabled),
                ])
                  ListTile(
                    title: Text(check.$1),
                    trailing: Icon(
                      check.$2
                          ? Icons.check_circle
                          : Icons.remove_circle_outline,
                    ),
                  ),
                if (exists) ...[
                  prompt(
                    l10n.recoveryCheck,
                    (key) async {
                      await service.check(key);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(l10n.recoveryValid)),
                        );
                      }
                    },
                    secret: true,
                    hint: l10n.matrixEnterRecoveryKey,
                  ),
                  prompt(
                    l10n.matrixRecoverKeys,
                    (key) async {
                      await service.authenticated(
                        () => service.recover(key),
                        password,
                      );
                      session.refresh();
                      if (mounted) {
                        setState(() => recovery = service.status());
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(l10n.matrixKeysLoaded)),
                        );
                      }
                    },
                    hint: l10n.matrixEnterRecoveryKey,
                    secret: true,
                  ),
                ],
                action(
                  exists ? l10n.recoveryReset : l10n.recoveryCreate,
                  () => _setup(exists),
                ),
              ];
            },
          ),
      ],
    ),
  );
}
