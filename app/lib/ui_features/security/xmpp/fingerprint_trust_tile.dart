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
    final muted = !row.active;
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
            FingerprintHeader(
              row: row,
              onSelected: enabled ? onTrustChanged : null,
            ),
            Text(
              [
                if (showPeerJid) row.peerJid,
                if (!row.active) l10n.fingerprintInactiveSummary,
                trustSummary(l10n, row.trust),
              ].join('\n'),
              style: context.appText.caption,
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
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: onCopy,
                    icon: const Icon(Icons.copy, size: 16),
                    label: Text(l10n.copyFingerprint),
                  ),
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

class FingerprintHeader extends StatelessWidget {
  const FingerprintHeader({
    super.key,
    required this.row,
    required this.onSelected,
  });
  final PeerFingerprintRow row;
  final ValueChanged<FingerprintTrust>? onSelected;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l.trustDeviceFingerprint(
                  row.deviceId,
                  row.omemo2 ? l.pqOmemoName : l.legacyOmemoName,
                ),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: row.active
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (!row.active) StatusLabel(l.omemoFingerprintInactive),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: FingerprintTrustMenu(row: row, onSelected: onSelected),
        ),
      ],
    );
  }
}

/// Only the status and arrow anchor the menu, independent of fingerprint length.
class FingerprintTrustMenu extends StatelessWidget {
  const FingerprintTrustMenu({
    super.key,
    required this.row,
    required this.onSelected,
  });
  final PeerFingerprintRow row;
  final ValueChanged<FingerprintTrust>? onSelected;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final label = Text(
      FingerprintTrustTile.trustLabel(l, row.trust),
      textAlign: TextAlign.end,
      style: theme.textTheme.labelLarge,
    );
    if (row.requiresVerification) return label;
    return PopupMenuButton<FingerprintTrust>(
      key: ValueKey(row.identity),
      position: PopupMenuPosition.under,
      tooltip: l.setFingerprintTrust,
      enabled: onSelected != null,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final choice in row.trustChoices)
          PopupMenuItem(
            value: choice,
            child: Text(FingerprintTrustTile.trustLabel(l, choice)),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 42),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: label),
            const Icon(Icons.arrow_drop_down, size: 22),
          ],
        ),
      ),
    );
  }
}
