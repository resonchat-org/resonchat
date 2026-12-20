// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/status_sharing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/security/app_lock.dart';

class PrivacyControls extends StatefulWidget {
  const PrivacyControls({super.key});
  @override
  State<PrivacyControls> createState() => _PrivacyControlsState();
}

class _PrivacyControlsState extends State<PrivacyControls> {
  static const _channel = MethodChannel('org.resonchat.resonchat/privacy');
  bool? screenshots;
  final sharing = <StatusSharing, bool>{};
  Future<void> _sharing(StatusSharing key, bool enabled) async {
    try {
      await key.write(appPrefs, enabled);
      sharing[key] = enabled;
      if (mounted) setState(() {});
      await Future.wait(
        accountHub.sessions
            .where((s) => key.appliesTo(s.account.protocol))
            .map((s) => s.setSharing(key, enabled)),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.operationFailed)));
      }
    }
  }

  StrangerMessages messages = StrangerMessages.review;
  bool invites = true, alerts = false, calls = false, loaded = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    for (final key in StatusSharing.values) {
      sharing[key] = await key.read(appPrefs);
    }
    messages = await appPrefs.strangerMessages();
    invites = await appPrefs.strangerInvites();
    alerts = await appPrefs.strangerAlerts();
    calls = await appPrefs.strangerCalls();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        screenshots = await _channel.invokeMethod<bool>('preventScreenshots');
      } on MissingPluginException {
        screenshots = null;
      }
    }
    if (mounted) setState(() => loaded = true);
  }

  Widget _sharingTile(StatusSharing key) {
    final l = context.l10n;
    final (icon, title, hint) = switch (key) {
      StatusSharing.timeZone => (
        Icons.public,
        l.shareTimeZone,
        l.shareTimeZoneHint,
      ),
      StatusSharing.presence => (
        Icons.circle_outlined,
        l.sharePresence,
        l.sharePresenceHint,
      ),
      StatusSharing.readReceipts => (
        Icons.done_all,
        l.readReceipts,
        l.readReceiptsSummary,
      ),
      StatusSharing.deliveryReceipts => (
        Icons.done,
        l.deliveryReceipts,
        l.deliveryReceiptsSummary,
      ),
      StatusSharing.typing => (
        Icons.edit_outlined,
        l.typingNotifications,
        l.typingNotificationsSummary,
      ),
    };
    return SwitchListTile(
      secondary: Icon(icon),
      title: Text(title),
      subtitle: Text(hint),
      value: sharing[key]!,
      onChanged: (v) => _sharing(key, v),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded) return const SizedBox.shrink();
    final l = context.l10n;
    Widget setting(
      String key,
      String title,
      bool value,
      ValueChanged<bool> update,
    ) => SwitchListTile(
      title: Text(title),
      value: value,
      onChanged: (v) async {
        await appPrefs.setString('stranger_$key', v ? '1' : '0');
        if (mounted) setState(() => update(v));
      },
    );
    return Column(
      children: [
        ListenableBuilder(
          listenable: AppLock.instance,
          builder: (_, _) {
            final lock = AppLock.instance;
            if (!lock.enabled) return const SizedBox.shrink();
            return ListTile(
              title: Text(l.lockDelay),
              subtitle: DropdownButton<int>(
                value: lock.seconds,
                isExpanded: true,
                items: [
                  for (final n in AppLock.delays)
                    DropdownMenuItem(
                      value: n,
                      child: Text(switch (n) {
                        -1 => l.lockOnLaunch,
                        0 => l.lockNow,
                        30 => '30 ${l.durationSeconds}',
                        _ => '${n ~/ 60} ${l.durationMinutes}',
                      }),
                    ),
                ],
                onChanged: (v) => lock.setDelay(v!),
              ),
            );
          },
        ),
        for (final key in StatusSharing.values)
          if (!key.xmppOnly ||
              accountHub.accounts.any((a) => key.appliesTo(a.protocol)))
            _sharingTile(key),
        if (screenshots case final value?)
          SwitchListTile(
            secondary: const Icon(Icons.screenshot),
            title: Text(l.preventScreenshots),
            value: value,
            onChanged: (v) async {
              final applied = await _channel.invokeMethod<bool>(
                'preventScreenshots',
                v,
              );
              if (mounted) setState(() => screenshots = applied);
            },
          ),
        ListTile(
          title: Text(l.strangerMessages),
          subtitle: DropdownButton<StrangerMessages>(
            isExpanded: true,
            value: messages,
            items: [
              for (final mode in StrangerMessages.values)
                DropdownMenuItem(
                  value: mode,
                  child: Text(
                    [
                      l.requestReview,
                      l.requestAllow,
                      l.requestDeny,
                    ][mode.index],
                  ),
                ),
            ],
            onChanged: (v) async {
              if (v == null) return;
              await appPrefs.setString('stranger_messages', v.name);
              if (mounted) setState(() => messages = v);
            },
          ),
        ),
        setting('invites', l.strangerInvites, invites, (v) => invites = v),
        setting('calls', l.strangerCalls, calls, (v) => calls = v),
        setting('alerts', l.strangerAlerts, alerts, (v) => alerts = v),
      ],
    );
  }
}
