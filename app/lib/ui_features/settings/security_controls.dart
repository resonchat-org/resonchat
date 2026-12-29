// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_features/app_lock/password_form.dart';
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
  @override
  void initState() {
    super.initState();
    if (SecurityControls.supportsScreenshots) {
      unawaited(_screenshots());
    }
  }

  final _methodField = GlobalKey<OptionFieldState<LockMethod>>();
  bool _enabling = false;
  bool _changing = false;

  String _label(LockMethod method) => method == LockMethod.pin
      ? context.l10n.appLockDisguise
      : context.l10n.appLockPassword;

  Future<String?> _prompt(LockMethod method, {required bool current}) =>
      method == LockMethod.pin
      ? showAppLockPinSheet(context, current: current)
      : showAppLockPasswordSheet(context, current: current);

  String _methodHint(LockMethod method) => method == LockMethod.pin
      ? context.l10n.appLockDisguiseHint
      : context.l10n.appLockPasswordHint;

  Future<void> _toggleLock(bool enable) async {
    if (!enable) return _changeLock(null);
    setState(() => _enabling = true);
    try {
      // Let the newly visible field lay out before it anchors its picker.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || AppLock.instance.enabled) return;
      final method = await _methodField.currentState?.pick();
      if (!mounted || method == null || AppLock.instance.enabled) return;
      await _changeLock(method);
    } finally {
      if (mounted) setState(() => _enabling = false);
    }
  }

  Future<void> _changeLock(LockMethod? target) async {
    if (_changing) return;
    final lock = AppLock.instance;
    final previous = lock.method;
    try {
      String? current;
      if (previous != null) {
        current = await _prompt(previous, current: true);
        if (!mounted || current == null || lock.locked) return;
      }
      final next = target == null
          ? null
          : await _prompt(target, current: false);
      if (!mounted || (target != null && next == null) || lock.locked) return;
      setState(() => _changing = true);
      final ok = await lock.change(
        current: current,
        next: next,
        method: target,
      );
      if (!ok && mounted) {
        _error(
          previous == LockMethod.pin
              ? context.l10n.appLockWrongPin
              : context.l10n.appLockWrongPassword,
        );
      }
    } catch (_) {
      if (mounted) _error(context.l10n.operationFailed);
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  void _error(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: AppLock.instance,
          builder: (_, _) {
            final lock = AppLock.instance;
            final enabled = lock.enabled;
            return Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.lock_outline),
                  title: Text(l.appLock),
                  subtitle: Text(
                    kIsWeb ? l.appLockUnsupported : l.appLockSummary,
                  ),
                  value: enabled,
                  onChanged: kIsWeb || _changing || _enabling
                      ? null
                      : _toggleLock,
                ),
                if (_changing) const LinearProgressIndicator(),
                if (!kIsWeb && (enabled || _enabling))
                  OptionField<LockMethod>(
                    key: _methodField,
                    tileIcon: Icons.key_outlined,
                    title: l.appLockMethod,
                    hint: l.appLockChooseMethod,
                    description: !enabled
                        ? null
                        : lock.method == LockMethod.pin
                        ? l.appLockDisguiseHint
                        : l.appLockSwitchHint,
                    value: lock.method,
                    options: LockMethod.values,
                    label: _label,
                    optionSubtitle: _methodHint,
                    onChanged: _changing || !enabled ? null : _changeLock,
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
                    onChanged: _changing ? null : lock.setDelay,
                  ),
                if (enabled)
                  ListTile(
                    leading: const Icon(Icons.password),
                    title: Text(
                      lock.method == LockMethod.pin
                          ? l.appLockChange
                          : l.changePassword,
                    ),
                    onTap: _changing ? null : () => _changeLock(lock.method),
                  ),
                if (enabled)
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: Text(l.appLockNow),
                    onTap: _changing ? null : lock.lockNow,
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
    );
  }
}

class StrangerControls extends StatefulWidget {
  const StrangerControls({super.key});

  @override
  State<StrangerControls> createState() => _StrangerControlsState();
}

class _StrangerControlsState extends State<StrangerControls> {
  StrangerMessages messages = StrangerMessages.review;
  bool invites = true, alerts = false, calls = false, loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    messages = await appPrefs.strangerMessages();
    invites = await appPrefs.strangerInvites();
    alerts = await appPrefs.strangerAlerts();
    calls = await appPrefs.strangerCalls();
    if (mounted) setState(() => loaded = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded) return const SizedBox.shrink();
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
    );
  }
}
