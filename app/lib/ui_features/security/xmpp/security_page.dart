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

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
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
  bool _cameraHintShown = false;
  ChatRef get _chat => ChatRef.tryParse(widget.chatJid)!;

  Future<void> _copyFingerprint(String fingerprint) async {
    final clean = fingerprint.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (clean.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: clean));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _scanQr() async {
    final current = ref.read(securityViewModelProvider(widget.chatJid));
    if (current.peerLoading || current.peerRefreshing || current.saving) {
      _snack(context.l10n.pleaseWaitForKeysToBeFetched);
      return;
    }
    final raw = await AppNavigator.of(context).scanQr();
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    final accountId = _chat.accountId;
    await handleQrScanResult(context, raw, accountId: accountId);
    if (!mounted) return;
    await ref.read(securityViewModelProvider(widget.chatJid).notifier).load();
    if (!mounted) return;
    final next = ref.read(securityViewModelProvider(widget.chatJid));
    final rows = next.peerRows ?? const <PeerFingerprintRow>[];
    if (rows.isNotEmpty &&
        rows.every((row) => row.trust == FingerprintTrust.verified)) {
      _snack(context.l10n.allOmemo2KeysHaveBeenVerified);
      DesktopWindows.finish(context);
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
    if (mounted) DesktopWindows.finish(context);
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

  Future<void> _confirmRemoveOwnDevice(PeerFingerprintRow row) async {
    final l10n = context.l10n;
    if (row.trust == FingerprintTrust.verified) {
      _snack(l10n.removeOmemoDeviceVerified);
      return;
    }
    final ok = await showConfirmationDialog(
      context,
      title: l10n.removeDevice,
      body: l10n.removeDeviceConfirm,
      actionLabel: l10n.removeDevice,
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final removed = await ref
        .read(securityViewModelProvider(widget.chatJid).notifier)
        .removeOwnDevice(row);
    if (!mounted) return;
    if (!removed) _snack(l10n.operationFailed);
  }

  Future<void> _showRowMenu(
    BuildContext rowContext,
    PeerFingerprintRow row, {
    bool allowRemove = false,
  }) async {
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
        if (allowRemove && !row.active)
          PopupMenuItem(
            value: 'remove',
            child: Row(
              children: [
                Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: 10),
                Text(
                  l10n.removeDevice,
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
    } else if (choice == 'remove') {
      await _confirmRemoveOwnDevice(row);
    }
  }

  Future<void> _done(Track track) async {
    final notifier = ref.read(
      securityViewModelProvider(widget.chatJid).notifier,
    );
    final ok = await notifier.commitTrusts(track: track);
    if (!mounted) return;
    if (!ok) {
      _snack(context.l10n.operationFailed);
      return;
    }
    DesktopWindows.finish(context, true);
  }

  static bool _rowTrusted(PeerFingerprintRow row, Track track) =>
      row.active &&
      (track == Track.pq ? row.omemo2 : !row.omemo2) &&
      (row.trust == FingerprintTrust.blind ||
          row.trust == FingerprintTrust.verified);

  static bool _accepted(Set<String> accepted, String jid) =>
      accepted.any((entry) => entry.toLowerCase() == jid.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = securityViewModelProvider(widget.chatJid);
    final ui = ref.watch(provider);
    ref.listen(provider, (previous, next) {
      if (!mounted) return;
      if (previous?.peerError == null && next.peerError != null) {
        _snack(l10n.errorFetchingOmemoKey);
      }
      if (previous?.peerRefreshing == true &&
          !next.peerRefreshing &&
          next.peerError == null &&
          (previous?.peerRows?.isEmpty ?? false) &&
          (next.peerRows?.isNotEmpty ?? false)) {
        if (next.peerRows!.any((row) => row.trust == FingerprintTrust.blind)) {
          _snack(l10n.blindlyTrustedOmemoKeys);
        }
      }
    });
    final track =
        ref.watch(chatTrackProvider(widget.chatJid)).value ?? Track.standard;
    final title = track == Track.pq
        ? l10n.trustOmemo2Fingerprints
        : l10n.trustLegacyOmemoFingerprints;
    final rows = ui.peerRows ?? const <PeerFingerprintRow>[];
    final ownRows = ui.ownRows ?? const <PeerFingerprintRow>[];
    final rowsByPeer = <String, List<PeerFingerprintRow>>{};
    for (final row in rows) {
      rowsByPeer.putIfAbsent(row.peerJid.toLowerCase(), () => []).add(row);
    }
    String peerTitle(String key) =>
        rowsByPeer[key]?.first.peerJid ??
        ui.groupMembers.firstWhere(
          (m) => m.toLowerCase() == key,
          orElse: () => key,
        );
    final keylessMembers = ui.isGroup
        ? [
            for (final member in ui.groupMembers)
              if (!rowsByPeer.containsKey(member.toLowerCase())) member,
          ]
        : const <String>[];
    final hasOwnKeys =
        ui.hybridFingerprint != null ||
        ui.legacyFingerprint != null ||
        ownRows.isNotEmpty;
    final hasKeys = hasOwnKeys || rows.isNotEmpty || keylessMembers.isNotEmpty;
    final busy = ui.peerLoading || ui.peerRefreshing || ui.saving;
    final peerBare = _chat.conversationId;
    final canCommit = !busy && _canCommit(ui, rowsByPeer, peerBare, track);
    final showError =
        !ui.peerLoading &&
        !ui.peerRefreshing &&
        rowsByPeer.isEmpty &&
        !(ui.isGroup && ui.groupMembers.isNotEmpty);
    final notifier = ref.read(provider.notifier);

    if (supportsQrScan && hasKeys && !_cameraHintShown && !busy) {
      _cameraHintShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _snack(l10n.useCameraIconToScanBarcode);
      });
    }

    Widget ownCopyRow(String fingerprint, String keyType) => _KeyRow(
      fingerprint: fingerprint,
      keyType: keyType,
      onCopy: () => unawaited(_copyFingerprint(fingerprint)),
    );

    Widget ownTrustRow(PeerFingerprintRow row) => _PeerKeyRow(
      row: row,
      onTrustChanged: (trust) => notifier.setPeerTrust(row, trust),
      onMenu: (rowContext) =>
          unawaited(_showRowMenu(rowContext, row, allowRemove: true)),
      onTapVerified: () => _snack(
        '${l10n.thisDeviceHasBeenVerified} ${l10n.longPressToDistrust}',
      ),
      onTapInactive: () => _snack(l10n.thisDeviceIsNoLongerInUse),
      onRemove: !row.active && row.trust != FingerprintTrust.verified
          ? () => unawaited(_confirmRemoveOwnDevice(row))
          : null,
    );

    Widget keylessCheckbox(String jid) => CheckboxListTile(
      contentPadding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
      controlAffinity: ListTileControlAffinity.leading,
      value: _accepted(ui.acceptedKeyless, jid),
      onChanged: busy
          ? null
          : (value) => notifier.setKeylessAccepted(jid, value ?? false),
      title: Text(
        l10n.sendWithoutThisParticipant,
        style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
      ),
    );

    Widget peerCard(String key) {
      final peerRows = rowsByPeer[key]!;
      final jid = peerTitle(key);
      final trusted = peerRows.any((row) => _rowTrusted(row, track));
      return _KeysCard(
        title: jid,
        children: [
          for (final row in peerRows)
            _PeerKeyRow(
              row: row,
              onTrustChanged: (trust) => notifier.setPeerTrust(row, trust),
              onMenu: (rowContext) => unawaited(_showRowMenu(rowContext, row)),
              onTapVerified: () => _snack(
                '${l10n.thisDeviceHasBeenVerified} ${l10n.longPressToDistrust}',
              ),
              onTapInactive: () => _snack(l10n.thisDeviceIsNoLongerInUse),
            ),
          if (ui.isGroup && !trusted && !busy) keylessCheckbox(jid),
        ],
      );
    }

    return ExpressiveScaffold(
      standalone: true,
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
                        : (ui.peerMutualPresence
                              ? l10n.trustKeysErrorServer
                              : l10n.trustKeysErrorPresence),
                    general: l10n.trustKeysErrorGeneral(l10n.appName, peerBare),
                    hint: ui.peerMutualPresence
                        ? null
                        : l10n.trustKeysErrorMutualHint,
                    onDisable: track == Track.none
                        ? null
                        : () => unawaited(_disableEncryption()),
                  ),
                if (hasOwnKeys)
                  _KeysCard(
                    title: ui.ownJid ?? l10n.appName,
                    children: [
                      if (ui.hybridFingerprint != null)
                        ownCopyRow(
                          ui.hybridFingerprint!,
                          l10n.omemoFingerprint(l10n.pqOmemoName),
                        ),
                      if (ui.legacyFingerprint != null)
                        ownCopyRow(
                          ui.legacyFingerprint!,
                          l10n.omemoFingerprint(l10n.legacyOmemoName),
                        ),
                      for (final row in ownRows) ownTrustRow(row),
                    ],
                  ),
                for (final key in rowsByPeer.keys) peerCard(key),
                for (final member in keylessMembers)
                  _KeysCard(
                    title: member,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                        child: Text(
                          ui.peerMutualPresence
                              ? l10n.trustKeysErrorServer
                              : l10n.trustKeysErrorPresence,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.35,
                          ),
                        ),
                      ),
                      keylessCheckbox(member),
                    ],
                  ),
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
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: [
                  TextButton(
                    onPressed: ui.saving
                        ? null
                        : () => DesktopWindows.finish(context),
                    child: Text(l10n.cancel),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: canCommit ? () => unawaited(_done(track)) : null,
                    child: Text(busy ? l10n.fetchingKeys : l10n.done),
                  ),
                ],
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
    String peerBare,
    Track track,
  ) {
    bool trustedOf(String jid) {
      final rows = rowsByPeer[jid.toLowerCase()] ?? const [];
      return rows.any((row) => _rowTrusted(row, track));
    }

    if (!ui.isGroup) return trustedOf(peerBare);
    if (ui.groupMembers.isEmpty) return false;
    var included = false;
    for (final jid in ui.groupMembers) {
      if (trustedOf(jid)) {
        included = true;
        continue;
      }
      if (_accepted(ui.acceptedKeyless, jid)) continue;
      return false;
    }
    return included;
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
    this.onRemove,
  });

  final PeerFingerprintRow row;
  final ValueChanged<FingerprintTrust> onTrustChanged;
  final ValueChanged<BuildContext> onMenu;
  final VoidCallback onTapVerified;
  final VoidCallback onTapInactive;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final verified = row.trust == FingerprintTrust.verified;
    final inactive = !row.active;
    final label = l10n.omemoFingerprint(
      row.omemo2 ? l10n.pqOmemoName : l10n.legacyOmemoName,
    );
    final keyType = inactive ? l10n.omemoFingerprintInactive(label) : label;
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
      action = onRemove == null
          ? Switch(value: false, onChanged: null)
          : IconButton(
              tooltip: l10n.removeDevice,
              onPressed: onRemove,
              iconSize: 20,
              icon: const Icon(Icons.delete_outline),
            );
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
  final String? hint;
  final VoidCallback? onDisable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ExpressiveCard(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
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
          if (hint case final hint?) ...[
            const SizedBox(height: 8),
            Text(
              hint,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ],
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
