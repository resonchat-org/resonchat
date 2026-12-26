// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';

class PrivacyControls extends StatefulWidget {
  const PrivacyControls({super.key, required this.hasXmpp});
  final bool hasXmpp;
  @override
  State<PrivacyControls> createState() => _PrivacyControlsState();
}

class _PrivacyControlsState extends State<PrivacyControls> {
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    for (final key in StatusSharing.values) {
      sharing[key] = await key.read(appPrefs);
    }
    if (mounted) setState(() {});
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
    if (sharing.length != StatusSharing.values.length) {
      return const SizedBox.shrink();
    }
    return Column(
      children: [
        for (final key in StatusSharing.values)
          if (!key.xmppOnly || widget.hasXmpp) _sharingTile(key),
      ],
    );
  }
}
