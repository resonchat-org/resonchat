// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';

class PrivacyControls extends StatefulWidget {
  const PrivacyControls({
    super.key,
    required this.hasXmpp,
    required this.deviceInfo,
  });
  final bool hasXmpp;
  final bool deviceInfo;

  static const _deviceKeys = {
    StatusSharing.appInfo,
    StatusSharing.osInfo,
    StatusSharing.timeZone,
  };

  static Iterable<StatusSharing> _keys(bool deviceInfo) => StatusSharing.values
      .where((key) => _deviceKeys.contains(key) == deviceInfo);

  static Iterable<StatusSharing> _visible(bool hasXmpp, bool deviceInfo) =>
      _keys(deviceInfo).where((key) => !key.xmppOnly || hasXmpp);

  static Iterable<String> titles(
    AppLocalizations l, {
    required bool hasXmpp,
    required bool deviceInfo,
  }) => _visible(hasXmpp, deviceInfo).map((key) => _presentation(l, key).$2);

  static (IconData, String, String) _presentation(
    AppLocalizations l,
    StatusSharing key,
  ) => switch (key) {
    StatusSharing.appInfo => (
      Icons.info_outline,
      l.shareAppInfo,
      l.shareAppInfoHint,
    ),
    StatusSharing.osInfo => (
      Icons.devices_outlined,
      l.shareOsInfo,
      l.shareOsInfoHint,
    ),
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

  @override
  State<PrivacyControls> createState() => _PrivacyControlsState();
}

class _PrivacyControlsState extends State<PrivacyControls> {
  final sharing = <StatusSharing, bool>{};
  Future<void> _sharing(StatusSharing key, bool enabled) async {
    try {
      await key.write(globalDatabase, enabled);
      sharing[key] = enabled;
      if (mounted) setState(() {});
      await Future.wait(
        accountHub.sessions
            .where((s) => key.appliesTo(s.account.protocol))
            .map((s) => s.setSharing(key, enabled)),
      );
    } catch (_) {
      if (mounted) {
        AppNotice.of(context).error(context.l10n.operationFailed);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    for (final key in PrivacyControls._keys(widget.deviceInfo)) {
      sharing[key] = await key.read(globalDatabase);
    }
    if (mounted) setState(() {});
  }

  Widget _sharingTile(StatusSharing key) {
    final (icon, title, hint) = PrivacyControls._presentation(
      context.l10n,
      key,
    );
    final enabled =
        key != StatusSharing.osInfo || sharing[StatusSharing.appInfo]!;
    return SwitchListTile(
      secondary: Icon(icon),
      title: Text(title),
      subtitle: Text(hint),
      value: enabled && sharing[key]!,
      onChanged: enabled ? (v) => _sharing(key, v) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (sharing.length != PrivacyControls._keys(widget.deviceInfo).length) {
      return const SizedBox.shrink();
    }
    return Column(
      children: [
        for (final key in PrivacyControls._visible(
          widget.hasXmpp,
          widget.deviceInfo,
        ))
          _sharingTile(key),
      ],
    );
  }
}
