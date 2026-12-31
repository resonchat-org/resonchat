// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Gajim CryptoTrustManager device row: fingerprint + Verified/Blind/Untrusted
// menu (never Undecided as a choice). Used for peer devices and for other
// devices on our own account (Gajim AccountOmemoTrustGroup).

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';

class FingerprintTrustTile extends StatelessWidget {
  const FingerprintTrustTile({
    super.key,
    required this.row,
    required this.onCopy,
    required this.onTrustChanged,
    this.showPeerJid = false,
    this.enabled = true,
    this.onRemove,
    this.margin = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  });

  final PeerFingerprintRow row;
  final VoidCallback onCopy;
  final ValueChanged<FingerprintTrust> onTrustChanged;
  final bool showPeerJid;
  final bool enabled;
  final VoidCallback? onRemove;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final stackLabel = row.omemo2 ? l10n.pqOmemoName : l10n.legacyOmemoName;
    final title = l10n.trustDeviceFingerprint(row.deviceId, stackLabel);
    final muted = !row.active;
    final trustChip = Chip(
      label: Text(trustLabel(l10n, row.trust)),
      visualDensity: VisualDensity.compact,
    );
    return Card(
      margin: margin,
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Wrap(
                spacing: 6,
                runSpacing: 3,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: muted ? tg.textSecondary : tg.textPrimary,
                    ),
                  ),
                  if (muted) StatusLabel(l10n.omemoFingerprintInactive),
                ],
              ),
              subtitle: Text(
                [
                  if (showPeerJid) row.peerJid,
                  if (!row.active) l10n.fingerprintInactiveSummary,
                  trustSummary(l10n, row.trust),
                ].join('\n'),
                style: context.appText.caption,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (enabled)
                    OptionButton<FingerprintTrust>(
                      title: l10n.setFingerprintTrust,
                      onSelected: onTrustChanged,
                      options: const [
                        FingerprintTrust.verified,
                        FingerprintTrust.blind,
                        FingerprintTrust.untrusted,
                      ].where((t) => t != row.trust),
                      label: (t) => trustLabel(l10n, t),
                      child: trustChip,
                    )
                  else
                    trustChip,
                  if (onRemove != null && !row.active)
                    IconButton(
                      tooltip: l10n.removeDevice,
                      onPressed: onRemove,
                      iconSize: 20,
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
            ),
            SelectableText(
              formatFingerprint(row.shownFingerprint),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: muted ? tg.textSecondary : tg.textPrimary,
                height: 1.6,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onCopy,
                icon: const Icon(Icons.copy, size: 16),
                label: Text(l10n.copyFingerprint),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String trustLabel(AppLocalizations l10n, FingerprintTrust t) =>
      switch (t) {
        FingerprintTrust.verified => l10n.fingerprintTrustVerified,
        FingerprintTrust.blind => l10n.fingerprintTrustBlind,
        FingerprintTrust.undecided => l10n.fingerprintTrustUndecided,
        FingerprintTrust.untrusted => l10n.fingerprintTrustUntrusted,
      };

  static String trustSummary(AppLocalizations l10n, FingerprintTrust t) =>
      switch (t) {
        FingerprintTrust.verified => l10n.fingerprintTrustVerifiedSummary,
        FingerprintTrust.blind => l10n.fingerprintTrustBlindSummary,
        FingerprintTrust.undecided => l10n.fingerprintTrustUndecidedSummary,
        FingerprintTrust.untrusted => l10n.fingerprintTrustUntrustedSummary,
      };
}
