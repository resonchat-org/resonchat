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
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/overlays/confirmation_dialog.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/qr/qr_scan_page.dart';
import 'package:resonchat/ui_features/qr/qr_scan_result.dart';
import 'package:resonchat/ui_features/security/xmpp/device_issue.dart';
import 'package:resonchat/ui_features/security/xmpp/fingerprint_trust_tile.dart';
import 'package:resonchat/ui_features/security/xmpp/security_viewmodel.dart';
import 'package:resonchat/ui_features/security/xmpp/send_review_panel.dart';

/// One navigation task throughout discovery, trust review and manual retries.
class SendReviewTask extends StatefulWidget {
  const SendReviewTask({
    super.key,
    required this.chatJid,
    required this.request,
  });
  final String chatJid;
  final SendReview request;
  @override
  State<SendReviewTask> createState() => _SendReviewTaskState();
}

class _SendReviewTaskState extends State<SendReviewTask> {
  SendReview? _current;
  bool _failed = false;
  String? _refreshing;
  @override
  void initState() {
    super.initState();
    final pending = widget.request.pending;
    if (pending != null) {
      unawaited(_load(pending));
    } else {
      _current = widget.request;
    }
  }

  Future<void> _load(Future<SendReview?> future) async {
    try {
      final review = await future;
      if (!mounted) return;
      if (review == null && _refreshing != null) {
        // A retry cannot accept a message on the sender's behalf.
        setState(() => _failed = true);
      } else if (review == null) {
        // Do not pop an unrelated route if the user has already cancelled.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ModalRoute.of(context)?.isCurrent != false) {
            DesktopWindows.finish(context, true);
          }
        });
        WidgetsBinding.instance.scheduleFrame();
      } else {
        setState(() {
          _current = review;
          _refreshing = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (mounted && ModalRoute.of(context)?.isCurrent != false) {
          DesktopWindows.finish(context, false);
        }
      },
    },
    child: Focus(autofocus: true, child: _body(context)),
  );

  Widget _body(BuildContext context) {
    final current = _current;
    if (current != null && !_failed) {
      return SecurityPage(
        refreshing: _refreshing,
        chatJid: widget.chatJid,
        review: current,
        onRefresh: (only) {
          if (_current != current || _refreshing != null) return;
          setState(() => _refreshing = only ?? '');
          unawaited(_load(Future.sync(() => current.refresh!(only))));
        },
      );
    }
    final l = context.l10n;
    return ExpressiveScaffold(
      standalone: true,
      title: l.keyReviewTitle,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!_failed) const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(_failed ? l.operationFailed : l.fetchingKeys),
            TextButton(
              onPressed: () => DesktopWindows.finish(context, false),
              child: Text(l.cancel),
            ),
          ],
        ),
      ),
    );
  }
}

class SecurityPage extends ConsumerStatefulWidget {
  const SecurityPage({
    super.key,
    required this.chatJid,
    this.review,
    this.onRefresh,
    this.refreshing,
  });
  final void Function(String?)? onRefresh;
  final String? refreshing;
  final SendReview? review;

  final String chatJid;

  @override
  ConsumerState<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends ConsumerState<SecurityPage> {
  NotifierProvider<SecurityViewModel, SecurityUiState> get _provider =>
      widget.review == null
      ? securityViewModelProvider(widget.chatJid)
      : sendReviewProvider((widget.chatJid, widget.review!));

  bool _cameraHintShown = false;
  SecurityUiState? _lastReview;
  ChatRef get _chat => ChatRef.tryParse(widget.chatJid)!;

  Future<void> _copyFingerprint(String fingerprint) async {
    final clean = fingerprint.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (clean.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: clean));
    if (!mounted) return;
    AppNotice.of(context).info(context.l10n.copied);
  }

  Future<void> _scanQr() async {
    final current = ref.read(_provider);
    if (current.peerLoading || current.peerRefreshing || current.saving) {
      AppNotice.of(context).info(context.l10n.pleaseWaitForKeysToBeFetched);
      return;
    }
    final raw = await AppNavigator.of(context).scanQr();
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    final accountId = _chat.accountId;
    await handleQrScanResult(context, raw, accountId: accountId);
    if (!mounted) return;
    await ref.read(_provider.notifier).load();
    if (!mounted) return;
    final next = ref.read(_provider);
    final rows = next.peerRows ?? const <PeerFingerprintRow>[];
    if (widget.review == null &&
        rows.isNotEmpty &&
        rows.every(
          (row) =>
              !row.requiresVerification &&
              row.trust == FingerprintTrust.verified,
        )) {
      AppNotice.of(context).success(context.l10n.allOmemo2KeysHaveBeenVerified);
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
    ref.read(_provider.notifier).setPeerTrust(row, FingerprintTrust.untrusted);
  }

  Future<void> _confirmRemoveOwnDevice(PeerFingerprintRow row) async {
    final l10n = context.l10n;
    if (row.trust == FingerprintTrust.verified) {
      AppNotice.of(context).warning(l10n.removeOmemoDeviceVerified);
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
    final removed = await ref.read(_provider.notifier).removeOwnDevice(row);
    if (!mounted) return;
    if (!removed) AppNotice.of(context).error(l10n.operationFailed);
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

  Future<void> _done(Track track, {bool remember = false}) async {
    final notifier = ref.read(_provider.notifier);
    final ok = await notifier.commitTrusts(track: track, remember: remember);
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    if (!ok) {
      AppNotice.of(context).error(context.l10n.operationFailed);
      return;
    }
    DesktopWindows.finish(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = _provider;
    final ui = ref.watch(provider);
    final track =
        widget.review?.track ??
        ref.watch(chatTrackProvider(widget.chatJid)).value ??
        Track.omemo;
    final review = widget.review;
    final notifier = ref.read(provider.notifier);
    Widget trustRow(PeerFingerprintRow row, {required bool own}) => _PeerKeyRow(
      row: row,
      onTrustChanged: (trust) => notifier.setPeerTrust(row, trust),
      onMenu: (rowContext) =>
          unawaited(_showRowMenu(rowContext, row, allowRemove: own)),
      onTapVerified: () => AppNotice.of(
        context,
      ).info('${l10n.thisDeviceHasBeenVerified} ${l10n.longPressToDistrust}'),
      onTapInactive: () =>
          AppNotice.of(context).info(l10n.thisDeviceIsNoLongerInUse),
      onRemove: own && !row.active && row.trust != FingerprintTrust.verified
          ? () => unawaited(_confirmRemoveOwnDevice(row))
          : null,
    );

    void copy(String fingerprint) => unawaited(_copyFingerprint(fingerprint));
    if (review != null) {
      if (!ui.peerLoading) _lastReview = ui;
      return SendReviewPanel(
        review: review,
        ui: ui.peerLoading && _lastReview != null
            ? _lastReview!.copyWith(peerLoading: true)
            : ui,
        trustRow: (row) => trustRow(row, own: false),
        copy: copy,
        refresh: review.refresh == null ? null : widget.onRefresh,
        refreshing: widget.refreshing,
        confirm: (remember) => unawaited(_done(track, remember: remember)),
      );
    }
    final issues = ui.issues;
    final byOwner = <String, KeyIssues>{};
    for (final entry in issues.entries) {
      (byOwner[entry.key.jid] ??= {})[entry.key] = entry.value;
    }
    final title = track == Track.pqOmemo
        ? l10n.trustOmemo2Fingerprints
        : l10n.trustLegacyOmemoFingerprints;
    KeyIssue? issueFor(PeerFingerprintRow row) => row.requiresVerification
        ? KeyIssue.security
        : row.omemo2 == (track == Track.pqOmemo)
        ? issues[row.target]
        : null;
    final rows = ui.peerRows ?? const <PeerFingerprintRow>[];
    final ownRows = ui.ownRows ?? const <PeerFingerprintRow>[];
    final rowsByPeer = <String, List<PeerFingerprintRow>>{};
    for (final row in rows) {
      rowsByPeer.putIfAbsent(row.peerJid.toLowerCase(), () => []).add(row);
    }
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
    final canCommit = !busy;
    final showError =
        issues.isEmpty &&
        !ui.peerLoading &&
        !ui.peerRefreshing &&
        rowsByPeer.isEmpty &&
        !(ui.isGroup && ui.groupMembers.isNotEmpty);
    if (supportsQrScan && hasKeys && !_cameraHintShown && !busy) {
      _cameraHintShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          AppNotice.of(context).info(l10n.useCameraIconToScanBarcode);
        }
      });
    }

    _KeyItem ownCopyRow(String fingerprint, {required bool hybrid}) => _KeyItem(
      (length: fingerprint.length, hybrid: hybrid, active: true),
      () => _KeyRow(
        fingerprint: fingerprint,
        keyType: l10n.omemoFingerprint(
          hybrid ? l10n.pqOmemoName : l10n.legacyOmemoName,
        ),
        onCopy: () => unawaited(_copyFingerprint(fingerprint)),
      ),
    );

    final linked = {
      for (final row in [...rows, ...ownRows])
        if (row.omemo2 == (track == Track.pqOmemo) && issueFor(row) != null)
          row.target,
    };
    void refresh([String? only]) =>
        unawaited(notifier.refresh(track, only: only));

    List<_KeyItem> unavailable(String jid) => [
      for (final entry
          in byOwner[jid]?.entries ?? const <MapEntry<KeyTarget, KeyIssue>>[])
        if (!linked.contains(entry.key))
          _KeyItem(
            (entry.value, entry.key.device?.toString().length),
            () => DeviceIssue(
              track: track,
              device: entry.key.device,
              issue: entry.value,
              retry: busy ? null : () => refresh(jid),
              copy: copy,
            ),
          ),
    ];

    _KeyItem device(PeerFingerprintRow row, {bool own = false}) => _KeyItem(
      (
        length: row.shownFingerprint.length,
        hybrid: row.omemo2,
        active: row.active,
        pending: row.trust == FingerprintTrust.undecided,
        issue: issueFor(row),
        previous: row.previousFingerprint?.length,
        digits: row.deviceId.toString().length,
        trustLabel: issueFor(row) == null ? null : row.trust,
      ),
      () {
        final issue = issueFor(row);
        if (issue == null) return trustRow(row, own: own);
        return DeviceIssue(
          track: row.omemo2 ? Track.pqOmemo : Track.omemo,
          device: row.deviceId,
          row: row,
          issue: issue,
          retry: busy ? null : () => refresh(row.peerJid),
          copy: copy,
        );
      },
    );
    final items = <_KeyItem>[
      if (hasOwnKeys) ...[
        _KeyItem.heading(ui.ownJid ?? l10n.appName),
        if (ui.hybridFingerprint case final fp?) ownCopyRow(fp, hybrid: true),
        if (ui.legacyFingerprint case final fp?) ownCopyRow(fp, hybrid: false),
        for (final row in ownRows) device(row, own: true),
        ...unavailable(ui.ownJid ?? ''),
      ],
      for (final peers in rowsByPeer.values) ...[
        _KeyItem.heading(peers.first.peerJid),
        for (final row in peers) device(row),
        ...unavailable(peers.first.peerJid),
      ],
      for (final jid in byOwner.keys)
        if (!rowsByPeer.containsKey(jid.toLowerCase()) &&
            (!hasOwnKeys || jid != ui.ownJid)) ...[
          _KeyItem.heading(jid),
          ...unavailable(jid),
        ],
      for (final member in keylessMembers.where(
        (jid) => !byOwner.containsKey(jid),
      )) ...[
        _KeyItem.heading(member),
        _KeyItem(
          'missing',
          () => Padding(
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
        ),
      ],
    ];

    return ExpressiveScaffold(
      standalone: true,
      title: title,
      actions: [
        IconButton(
          tooltip: l10n.refresh,
          onPressed: busy ? null : () => refresh(),
          icon: const Icon(Icons.refresh),
        ),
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
            child: _KeyList(
              items: items,
              before: [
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
              ],
              after: [
                if (ui.canReset)
                  TextButton(
                    onPressed: busy
                        ? null
                        : () async {
                            try {
                              await notifier.restoreReminders(track);
                            } catch (_) {
                              if (context.mounted) {
                                AppNotice.of(context)
                                    .error(l10n.operationFailed);
                              }
                            }
                          },
                    child: Text(l10n.keyReset),
                  ),
                if (!showError && ui.peerError != null)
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
              child: OverflowBar(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: ui.saving
                        ? null
                        : () => DesktopWindows.finish(context),
                    child: Text(l10n.cancel),
                  ),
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
}

// Only headings vary by address. Device actions all occupy the same slot.
class _KeyItem {
  _KeyItem(this.kind, this.build) : title = null;
  _KeyItem.heading(this.title) : kind = null, build = null;
  final String? title;
  final Object? kind;
  final Widget Function()? build;
}

class _KeyList extends StatelessWidget {
  const _KeyList({
    required this.items,
    required this.before,
    required this.after,
  });
  final List<_KeyItem> items;
  final List<Widget> before, after;

  static const _titlePadding = EdgeInsets.fromLTRB(16, 16, 16, 4);
  static const _side = 12.0;
  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleLarge!
        .copyWith(fontWeight: FontWeight.w600);
    final samples = <Object, Widget Function()>{};
    for (final item in items) {
      if (item.kind case final kind?) samples[kind] ??= item.build!;
    }
    final layout = _KeyLayout(
      items,
      samples.keys,
      Directionality.of(context),
      MediaQuery.textScalerOf(context),
      Localizations.localeOf(context),
      style,
    );
    Widget row(BuildContext context, int index) {
      final item = items[index];
      final first = item.title != null;
      final last = layout.isLast(index);
      const radius = Radius.circular(AppDimens.cardRadius);
      return ExpressiveCard(
        margin: EdgeInsets.fromLTRB(
          _side,
          first ? _gap : 0,
          _side,
          last ? _gap : 0,
        ),
        padding: EdgeInsets.zero,
        borderRadius: BorderRadius.vertical(
          top: first ? radius : Radius.zero,
          bottom: last ? radius : Radius.zero,
        ),
        child: first
            ? Padding(
                padding: _titlePadding,
                child: Text(
                  item.title!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              )
            : item.build!(),
      );
    }

    return CustomMultiChildLayout(
      delegate: layout,
      children: [
        for (final entry in samples.entries)
          LayoutId(
            id: entry.key,
            child: Visibility(
              visible: false,
              maintainSize: true,
              maintainState: true,
              maintainAnimation: true,
              child: entry.value(),
            ),
          ),
        LayoutId(
          id: _KeyLayout.viewport,
          child: CustomScrollView(
            slivers: [
              const SliverPadding(padding: EdgeInsets.only(top: 6)),
              for (final child in before) SliverToBoxAdapter(child: child),
              if (items.isNotEmpty)
                SliverVariedExtentList(
                  delegate: _KeyDelegate(row, layout),
                  itemExtentBuilder: (index, _) =>
                      index < items.length ? layout.extents[index] : null,
                ),
              for (final child in after) SliverToBoxAdapter(child: child),
              const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
            ],
          ),
        ),
      ],
    );
  }
}

// Measure one sample per layout at the actual card width before laying out
// the viewport. No frame callbacks, per-device keys or scroll-time measuring.
class _KeyLayout extends MultiChildLayoutDelegate {
  _KeyLayout(
    this.items,
    this.kinds,
    this.direction,
    this.scaler,
    this.locale,
    this.style,
  );
  static const viewport = Object();
  final List<_KeyItem> items;
  final Iterable<Object> kinds;
  final TextDirection direction;
  final TextScaler scaler;
  final Locale locale;
  final TextStyle style;
  final extents = <double>[];
  double total = 0;
  bool isLast(int index) =>
      index + 1 == items.length || items[index + 1].title != null;

  @override
  void performLayout(Size size) {
    final width = (size.width - 2 * _KeyList._side).clamp(0.0, double.infinity);
    final heights = {
      for (final kind in kinds)
        kind: layoutChild(kind, BoxConstraints.tightFor(width: width)).height,
    };
    final painter = TextPainter(
      textDirection: direction,
      textScaler: scaler,
      locale: locale,
      maxLines: 2,
      ellipsis: '…',
    );
    final titleWidth = (width - _KeyList._titlePadding.horizontal).clamp(
      0.0,
      double.infinity,
    );
    extents.clear();
    total = 0;
    for (final (index, item) in items.indexed) {
      double height;
      if (item.title case final title?) {
        painter.text = TextSpan(text: title, style: style);
        painter.layout(maxWidth: titleWidth);
        height =
            painter.height + _KeyList._titlePadding.vertical + _KeyList._gap;
      } else {
        height = heights[item.kind]!;
      }
      if (isLast(index)) height += _KeyList._gap;
      extents.add(height);
      total += height;
    }
    painter.dispose();
    layoutChild(viewport, BoxConstraints.tight(size));
  }

  @override
  bool shouldRelayout(_KeyLayout oldDelegate) => true;
}

class _KeyDelegate extends SliverChildBuilderDelegate {
  _KeyDelegate(super.builder, this.layout)
    : super(childCount: layout.items.length);
  final _KeyLayout layout;
  @override
  double estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => layout.total;
}

class _KeyRow extends StatelessWidget {
  const _KeyRow({
    required this.fingerprint,
    required this.keyType,
    this.action,
    this.actionWidth = 48,
    this.muted = false,
    this.deviceTitle,
    this.onCopy,
    this.onLongPress,
    this.onSecondaryTap,
    this.onTap,
  });

  final String fingerprint;
  final String keyType;
  final Widget? action;
  final double actionWidth;
  final bool muted;
  final String? deviceTitle;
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
                if (deviceTitle case final title?)
                  Text(title, style: theme.textTheme.titleSmall),
                Text(
                  formatFingerprint(fingerprint),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                    color: keyColor,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 2),
                if (muted) StatusLabel(context.l10n.omemoFingerprintInactive),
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
            width: actionWidth,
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
    final label = l10n.trustDeviceFingerprint(
      row.deviceId,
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
      action = onRemove == null
          ? Switch(value: false, onChanged: null)
          : IconButton(
              tooltip: l10n.removeDevice,
              onPressed: onRemove,
              iconSize: 20,
              icon: const Icon(Icons.delete_outline),
            );
    } else {
      final blind = row.trust == FingerprintTrust.blind;
      final toggle = Switch(
        value: blind,
        thumbIcon: blind
            ? const WidgetStatePropertyAll(Icon(Icons.warning_amber_rounded))
            : null,
        onChanged: (value) => onTrustChanged(
          value ? FingerprintTrust.blind : FingerprintTrust.untrusted,
        ),
      );
      action = row.trust == FingerprintTrust.undecided
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: l10n.distrustOmemoKey,
                  icon: const Icon(Icons.gpp_bad_outlined),
                  onPressed: () => onTrustChanged(FingerprintTrust.untrusted),
                ),
                toggle,
              ],
            )
          : Tooltip(
              message: blind
                  ? l10n.fingerprintTrustBlindSummary
                  : l10n.fingerprintTrustUntrustedSummary,
              child: toggle,
            );
    }
    return Builder(
      builder: (rowContext) => _KeyRow(
        fingerprint: row.shownFingerprint,
        deviceTitle: label,
        keyType: FingerprintTrustTile.trustLabel(l10n, row.trust),
        action: action,
        actionWidth: !inactive && row.trust == FingerprintTrust.undecided
            ? 112
            : 48,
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
