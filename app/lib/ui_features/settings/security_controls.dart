// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/settings/app_lock_pin_sheet.dart';

class SecurityControls extends StatefulWidget {
  const SecurityControls({super.key});
  static bool get supportsScreenshots =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  @override
  State<SecurityControls> createState() => _SecurityControlsState();
}

class _SecurityControlsState extends State<SecurityControls> {
  static const _channel = MethodChannel('org.resonchat.resonchat/privacy');
  bool? screenshots;
  StrangerMessages messages = StrangerMessages.review;
  bool invites = true, alerts = false, calls = false, loaded = false;
  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (SecurityControls.supportsScreenshots) {
      unawaited(_screenshots());
    }
  }

  Future<void> _toggleAppLock(bool enable) async {
    final lock = AppLock.instance;
    if (!enable) {
      await lock.clearPassword();
      return;
    }
    final pin = await showAppLockPinSheet(context);
    if (pin == null || !mounted) return;
    await lock.setPassword(pin);
    await lock.setEnabled(true);
    lock.unlock();
  }

  Future<void> _load() async {
    messages = await appPrefs.strangerMessages();
    invites = await appPrefs.strangerInvites();
    alerts = await appPrefs.strangerAlerts();
    calls = await appPrefs.strangerCalls();
    if (mounted) setState(() => loaded = true);
  }

  Future<void> _screenshots([bool? value]) async {
    try {
      final applied = await _channel.invokeMethod<bool>(
        'preventScreenshots',
        value,
      );
      if (mounted) setState(() => screenshots = applied);
    } on MissingPluginException {
      if (mounted && screenshots != null) setState(() => screenshots = null);
    } on PlatformException {
      if (value != null && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.operationFailed)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    Widget setting(
      String key,
      IconData icon,
      String title,
      String summary,
      bool value,
      ValueChanged<bool> update,
    ) => SwitchListTile(
      secondary: Icon(icon),
      title: Text(title),
      subtitle: Text(summary),
      value: value,
      onChanged: (v) async {
        await appPrefs.setString('stranger_$key', v ? '1' : '0');
        if (mounted) setState(() => update(v));
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpressiveGroup(
          children: [
            ListenableBuilder(
              listenable: AppLock.instance,
              builder: (_, _) {
                final lock = AppLock.instance;
                final enabled = lock.enabled && lock.hasPassword;
                return Column(
                  children: [
                    SwitchListTile(
                      secondary: const Icon(Icons.visibility_off_outlined),
                      title: Text(l.appLock),
                      subtitle: Text(l.appLockSummary),
                      value: enabled,
                      onChanged: _toggleAppLock,
                    ),
                    if (enabled)
                      OptionField<int>(
                        tileIcon: Icons.timer_outlined,
                        title: l.lockDelay,
                        description: l.lockDelaySummary,
                        value: lock.seconds,
                        options: AppLock.delays,
                        label: (n) => switch (n) {
                          -1 => l.lockOnLaunch,
                          0 => l.lockNow,
                          < 60 => l.durationSeconds(n),
                          _ => l.durationMinutes(n ~/ 60),
                        },
                        onChanged: lock.setDelay,
                      ),
                  ],
                );
              },
            ),
            if (screenshots case final value?)
              SwitchListTile(
                secondary: const Icon(Icons.screenshot),
                title: Text(l.preventScreenshots),
                subtitle: Text(l.preventScreenshotsSummary),
                value: value,
                onChanged: _screenshots,
              ),
          ],
        ),
        if (loaded) ...[
          ExpressiveSectionLabel(l.settingsStrangers),
          ExpressiveGroup(
            children: [
              OptionField<StrangerMessages>(
                tileIcon: Icons.mark_chat_unread_outlined,
                title: l.strangerMessages,
                description: l.strangerMessagesSummary,
                value: messages,
                options: StrangerMessages.values,
                label: (mode) => switch (mode) {
                  StrangerMessages.review => l.reviewFirst,
                  StrangerMessages.allow => l.allowAction,
                  StrangerMessages.ignore => l.ignoreAction,
                },
                onChanged: (v) async {
                  await appPrefs.setString('stranger_messages', v.name);
                  if (mounted) setState(() => messages = v);
                },
              ),
              setting(
                'invites',
                Icons.group_add_outlined,
                l.strangerInvites,
                l.strangerInvitesSummary,
                invites,
                (v) => invites = v,
              ),
              setting(
                'calls',
                Icons.call_outlined,
                l.strangerCalls,
                l.strangerCallsSummary,
                calls,
                (v) => calls = v,
              ),
              setting(
                'alerts',
                Icons.notifications_outlined,
                l.strangerAlerts,
                l.strangerAlertsSummary,
                alerts,
                (v) => alerts = v,
              ),
            ],
          ),
        ],
      ],
    );
  }
}
