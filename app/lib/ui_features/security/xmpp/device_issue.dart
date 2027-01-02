// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/ui_features/security/xmpp/fingerprint_trust_tile.dart';

/// A list failure belongs to the owner. Bundle failures always retain a
/// device row, even on first contact when there is no local fingerprint.
class DeviceIssue extends StatelessWidget {
  const DeviceIssue({
    super.key,
    required this.track,
    required this.device,
    required this.issue,
    this.row,
    this.trustRow,
    this.retry,
    required this.copy,
  });

  final Track track;
  final int? device;
  final KeyIssue issue;
  final PeerFingerprintRow? row;
  final Widget? trustRow;
  final VoidCallback? retry;
  final ValueChanged<String> copy;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final danger = issue == KeyIssue.security;
    final color = danger
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    final label = switch (issue) {
      KeyIssue.temporary => l.keyTemporary,
      KeyIssue.missing => device == null ? l.keyMissing : l.keyNoBundle,
      KeyIssue.restricted => l.keyRestricted,
      KeyIssue.security => l.keySecurity,
    };
    final saved = row?.shownFingerprint;
    final previous = row?.previousFingerprint;
    Widget fingerprint(String title, String value) => Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.labelMedium),
              Text(
                formatFingerprint(value),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: () => copy(value),
          icon: const Icon(Icons.copy_outlined, size: 18),
          tooltip: l.copyFingerprint,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (trustRow != null)
            trustRow!
          else if (device case final id?) ...[
            Text(
              l.trustDeviceFingerprint(
                id,
                track == Track.pqOmemo ? l.pqOmemoName : l.legacyOmemoName,
              ),
              style: theme.textTheme.titleSmall,
            ),
            if (row case final r?)
              Text(
                FingerprintTrustTile.trustLabel(l, r.trust),
                style: theme.textTheme.labelMedium,
              ),
            if (saved == null)
              Text(l.keyNoFingerprint, style: theme.textTheme.bodyMedium)
            else if (previous != null && previous != saved) ...[
              fingerprint(l.keySavedFingerprint, previous),
              fingerprint(l.keyCurrentFingerprint, saved),
            ] else
              fingerprint(l.keySavedFingerprint, saved),
          ],
          Row(
            children: [
              Icon(
                danger ? Icons.gpp_bad_outlined : Icons.info_outline,
                color: color,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(color: color),
                ),
              ),
              if (retry != null && !danger)
                IconButton(
                  tooltip: l.keyRetry,
                  onPressed: retry,
                  icon: const Icon(Icons.refresh),
                ),
            ],
          ),
          if (danger)
            Text(
              previous == null ? l.keyUnverifiedBundle : l.keyIdentityWarning,
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
