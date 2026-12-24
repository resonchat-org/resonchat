// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Key trust screen aligned with monocles TrustKeysActivity: own key card,
// one card per contact, fingerprint rows with switch / verified icon, QR
// scanning and a Cancel / Done bar. Trust choices commit on Done.

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/qr/qr_scan_page.dart';
import 'package:resonchat/ui_features/qr/qr_scan_result.dart';
import 'package:resonchat/ui_features/security/xmpp/security_viewmodel.dart';

class SecurityPage extends ConsumerStatefulWidget {
  const SecurityPage({super.key, required this.chatJid});

  final String chatJid;

  @override
  ConsumerState<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends ConsumerState<SecurityPage> {
  Future<void> _copyFingerprint(String fingerprint) async {
    final clean = fingerprint.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (clean.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: clean));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
  }

  Future<void> _scanQr() async {
    final raw = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const QrScanPage()));
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    final accountId = resolveChatKey(widget.chatJid).session.account.id;
    await handleQrScanResult(context, raw, accountId: accountId);
    if (mounted) {
      await ref.read(securityViewModelProvider(widget.chatJid).notifier).load();
    }
  }

  Future<void> _disableEncryption() async {
    final l10n = context.l10n;
    final ok = await showConfirmationDialog(
      context,
      title: l10n.disableEncryption,
      body: l10n.disableEncryptionMessage,
      actionLabel: l10n.disableNow,
      destructive: true,
    );
    if (ok != true || !mounted) return;
    await setChatTrack(ref, widget.chatJid, Track.none);
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _confirmDistrust(PeerFingerprintRow row) async {
    final l10n = context.l10n;
    final ok = await showConfirmationDialog(
      context,
      title: l10n.distrustOmemoKey,
      body: l10n.distrustOmemoKeyText,
      actionLabel: l10n.distrustOmemoKey,
      destructive: true,
    );
    if (ok != true || !mounted) return;
    ref
        .read(securityViewModelProvider(widget.chatJid).notifier)
        .setPeerTrust(row, FingerprintTrust.untrusted);
  }

  Future<void> _showRowMenu(
    BuildContext rowContext,
    PeerFingerprintRow row,
  ) async {
    final l10n = context.l10n;
    final box = rowContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        box.localToGlobal(Offset.zero, ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );
    final verified = row.trust == FingerprintTrust.verified;
    final canDistrust =
        verified ||
        (!row.active &&
            (row.trust == FingerprintTrust.blind ||
                row.trust == FingerprintTrust.verified));
    final choice = await showMenu<String>(
      context: context,
      position: position,
      items: [
        PopupMenuItem(
          value: 'copy',
          child: Row(
            children: [
              const Icon(Icons.copy_outlined, size: 18),
              const SizedBox(width: 10),
              Text(l10n.copyFingerprint),
            ],
          ),
        ),
        if (canDistrust)
          PopupMenuItem(
            value: 'distrust',
            child: Row(
              children: [
                Icon(
                  Icons.gpp_bad_outlined,
                  size: 18,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: 10),
                Text(
                  l10n.distrustOmemoKey,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ),
          ),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'copy') {
      await _copyFingerprint(row.shownFingerprint);
    } else if (choice == 'distrust') {
      await _confirmDistrust(row);
    }
  }

  Future<void> _done() async {
    final notifier = ref.read(
      securityViewModelProvider(widget.chatJid).notifier,
    );
    final ok = await notifier.commitTrusts();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.operationFailed)));
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ui = ref.watch(securityViewModelProvider(widget.chatJid));
    ref.watch(chatTrackProvider(widget.chatJid));
    final track =
        ref.read(chatTrackProvider(widget.chatJid)).value ?? Track.standard;
    final title = track == Track.pq
        ? l10n.trustOmemo2Fingerprints
        : l10n.trustLegacyOmemoFingerprints;
    final rows = ui.peerRows ?? const <PeerFingerprintRow>[];
    final rowsByPeer = <String, List<PeerFingerprintRow>>{};
    for (final row in rows) {
      rowsByPeer.putIfAbsent(row.peerJid, () => []).add(row);
    }
    final hasOwnKeys =
        ui.hybridFingerprint != null || ui.legacyFingerprint != null;
    final hasKeys = hasOwnKeys || rows.isNotEmpty;
    final busy = ui.peerLoading || ui.peerRefreshing || ui.saving;
    final canCommit = !busy && _canCommit(ui, rowsByPeer);
    final peerBare = resolveChatKey(widget.chatJid).jid;
    final showError =
        !ui.peerLoading && !ui.peerRefreshing && rowsByPeer.isEmpty;
    final notifier = ref.read(
      securityViewModelProvider(widget.chatJid).notifier,
    );

    Widget ownRow(String fingerprint, String keyType) => _KeyRow(
      fingerprint: fingerprint,
      keyType: keyType,
      onCopy: () => unawaited(_copyFingerprint(fingerprint)),
    );

    Widget peerCard(
      String peerJid,
      List<PeerFingerprintRow> peerRows,
    ) => _KeysCard(
      title: peerJid,
      children: [
        for (final row in peerRows)
          _PeerKeyRow(
            row: row,
            onTrustChanged: (trust) => notifier.setPeerTrust(row, trust),
            onMenu: (rowContext) => unawaited(_showRowMenu(rowContext, row)),
            onTapVerified: () => ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  '${l10n.thisDeviceHasBeenVerified} ${l10n.longPressToDistrust}',
                ),
              ),
            ),
            onTapInactive: () => ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(l10n.thisDeviceIsNoLongerInUse)),
            ),
          ),
      ],
    );

    return ExpressiveScaffold(
      title: title,
      actions: [
        if (supportsQrScan && hasKeys)
          IconButton(
            tooltip: l10n.scanQrCode,
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () => unawaited(_scanQr()),
          ),
      ],
      body: Column(
        children: [
          if (ui.peerLoading || ui.peerRefreshing)
            const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(top: 6, bottom: 24),
              children: [
                if (showError)
                  _ErrorCard(
                    title: l10n.trustKeysErrorTitle,
                    error: ui.peerError != null
                        ? l10n.trustKeysErrorBundle
                        : l10n.trustKeysErrorPresence,
                    general: l10n.trustKeysErrorGeneral(l10n.appName, peerBare),
                    hint: l10n.trustKeysErrorMutualHint,
                    onDisable: track == Track.none
                        ? null
                        : () => unawaited(_disableEncryption()),
                  ),
                if (hasOwnKeys)
                  _KeysCard(
                    title: ui.ownJid ?? l10n.appName,
                    children: [
                      if (ui.hybridFingerprint != null)
                        ownRow(
                          ui.hybridFingerprint!,
                          l10n.omemoFingerprint(l10n.pqOmemoName),
                        ),
                      if (ui.legacyFingerprint != null)
                        ownRow(
                          ui.legacyFingerprint!,
                          l10n.omemoFingerprint(l10n.legacyOmemoName),
                        ),
                    ],
                  ),
                for (final entry in rowsByPeer.entries)
                  peerCard(entry.key, entry.value),
                if (!showError && rowsByPeer.isNotEmpty && ui.peerError != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
                    child: Text(
                      l10n.peerFingerprintsLoadFailed,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Material(
            color: scheme.surface,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: ui.saving
                          ? null
                          : () => Navigator.of(context).maybePop(),
                      child: Text(l10n.cancel),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: canCommit ? () => unawaited(_done()) : null,
                      child: Text(busy ? l10n.fetchingKeys : l10n.done),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _canCommit(
    SecurityUiState ui,
    Map<String, List<PeerFingerprintRow>> rowsByPeer,
  ) {
    if (rowsByPeer.isEmpty) return false;
    for (final rows in rowsByPeer.values) {
      final trusted = rows.any(
        (row) =>
            row.trust == FingerprintTrust.blind ||
            row.trust == FingerprintTrust.verified,
      );
      if (!trusted) return false;
    }
    return true;
  }
}

class _KeysCard extends StatelessWidget {
  const _KeysCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpressiveCard(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ...children,
        ],
      ),
    );
  }
}

class _KeyRow extends StatelessWidget {
  const _KeyRow({
    required this.fingerprint,
    required this.keyType,
    this.action,
    this.muted = false,
    this.onCopy,
    this.onLongPress,
    this.onSecondaryTap,
    this.onTap,
  });

  final String fingerprint;
  final String keyType;
  final Widget? action;
  final bool muted;
  final VoidCallback? onCopy;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final keyColor = muted ? scheme.onSurfaceVariant : scheme.onSurface;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formatFingerprint(fingerprint),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                    color: keyColor,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  keyType,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: muted ? scheme.onSurfaceVariant : scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child:
                  action ??
                  (onCopy == null
                      ? const SizedBox.shrink()
                      : IconButton(
                          tooltip: context.l10n.copyFingerprint,
                          onPressed: onCopy,
                          iconSize: 20,
                          icon: const Icon(Icons.copy_outlined),
                        )),
            ),
          ),
        ],
      ),
    );
    if (onLongPress == null && onSecondaryTap == null && onTap == null) {
      return row;
    }
    return Builder(
      builder: (rowContext) => InkWell(
        onTap: onTap,
        onLongPress: onLongPress == null ? null : () => onLongPress!(),
        onSecondaryTap: onSecondaryTap,
        child: row,
      ),
    );
  }
}

class _PeerKeyRow extends StatelessWidget {
  const _PeerKeyRow({
    required this.row,
    required this.onTrustChanged,
    required this.onMenu,
    required this.onTapVerified,
    required this.onTapInactive,
  });

  final PeerFingerprintRow row;
  final ValueChanged<FingerprintTrust> onTrustChanged;
  final ValueChanged<BuildContext> onMenu;
  final VoidCallback onTapVerified;
  final VoidCallback onTapInactive;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final verified = row.trust == FingerprintTrust.verified;
    final inactive = !row.active;
    final keyType = inactive
        ? l10n.omemoFingerprintInactive(
            l10n.omemoFingerprint(
              row.omemo2 ? l10n.pqOmemoName : l10n.legacyOmemoName,
            ),
          )
        : l10n.omemoFingerprint(
            row.omemo2 ? l10n.pqOmemoName : l10n.legacyOmemoName,
          );
    final Widget action;
    if (verified) {
      action = Icon(
        Icons.verified_user,
        size: 26,
        color: inactive
            ? scheme.primary.withValues(alpha: 0.44)
            : scheme.primary,
      );
    } else if (inactive) {
      action = Switch(value: false, onChanged: null);
    } else {
      action = Switch(
        value: row.trust == FingerprintTrust.blind,
        onChanged: (value) => onTrustChanged(
          value ? FingerprintTrust.blind : FingerprintTrust.untrusted,
        ),
      );
    }
    return Builder(
      builder: (rowContext) => _KeyRow(
        fingerprint: row.shownFingerprint,
        keyType: keyType,
        action: action,
        muted: inactive,
        onTap: verified ? onTapVerified : (inactive ? onTapInactive : null),
        onLongPress: () => onMenu(rowContext),
        onSecondaryTap: () => onMenu(rowContext),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({
    required this.title,
    required this.error,
    required this.general,
    required this.hint,
    required this.onDisable,
  });

  final String title;
  final String error;
  final String general;
  final String hint;
  final VoidCallback? onDisable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ExpressiveCard(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(error, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            general,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            hint,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          if (onDisable != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: onDisable,
                child: Text(context.l10n.disableEncryption),
              ),
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }
}
