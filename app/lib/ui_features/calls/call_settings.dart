// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';

Future<bool> confirmCallPolicy(
  BuildContext context, {
  required bool proxy,
  required bool enabled,
}) async {
  if (!proxy || !enabled) return true;
  final l = context.l10n;
  return await showAdaptiveForm<bool>(
        size: FormSize.confirmation,
        context: context,
        builder: (context) => AdaptiveDialog(
          title: Text(l.callWarning),
          content: Text(l.callPrivacy),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.callProceed),
            ),
          ],
        ),
      ) ??
      false;
}

class CallSettings extends StatefulWidget {
  const CallSettings({super.key});
  @override
  State<CallSettings> createState() => _CallSettingsState();
}

class _CallSettingsState extends State<CallSettings> {
  bool saving = false;
  Future<void> save(bool enabled, bool relay) async {
    setState(() => saving = true);
    try {
      if (!await confirmCallPolicy(
        context,
        proxy: appNetwork.config.enabled,
        enabled: enabled,
      )) {
        return;
      }
      if (!enabled) calls.configure(false, relay);
      await globalDatabase.preferencesDao.setCallPolicy(enabled, relay);
      calls.configure(enabled, relay);
    } catch (_) {
      if (mounted) {
        AppNotice.of(context).error(context.l10n.callSettingsSaveFailed);
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: calls,
      builder: (context, _) => Column(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.phone_in_talk_outlined),
            title: Text(l.allowCalls),
            subtitle: Text(l.callPrivacy),
            value: calls.enabled,
            onChanged: saving ? null : (v) => save(v, calls.relay),
          ),
          if (calls.enabled)
            SwitchListTile(
              secondary: const Icon(Icons.security),
              title: Text(l.callRelay),
              subtitle: Text(l.callRelayHint),
              value: calls.relay,
              onChanged: saving || calls.current != null
                  ? null
                  : (v) => save(true, v),
            ),
        ],
      ),
    );
  }
}
