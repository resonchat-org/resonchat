// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/security/xmpp/device_issue.dart';
import 'package:resonchat/ui_features/security/xmpp/security_viewmodel.dart';

class SendReviewPanel extends StatefulWidget {
  const SendReviewPanel({
    super.key,
    required this.review,
    required this.ui,
    required this.trustRow,
    required this.copy,
    required this.refresh,
    required this.refreshing,
    required this.confirm,
  });

  final SendReview review;
  final SecurityUiState ui;
  final Widget Function(PeerFingerprintRow) trustRow;
  final ValueChanged<String> copy;
  final ValueChanged<String?>? refresh;
  final String? refreshing;
  final ValueChanged<bool> confirm;

  @override
  State<SendReviewPanel> createState() => _SendReviewPanelState();
}

class _SendReviewPanelState extends State<SendReviewPanel> {
  final _expanded = <String, bool>{};
  late bool _remember = widget.review.choices?.remember ?? false;

  @override
  void didUpdateWidget(SendReviewPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.review != oldWidget.review) {
      _remember = widget.review.choices?.remember ?? false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = widget.ui;
    final review = widget.review;
    final l = context.l10n;
    final busy = ui.peerLoading || ui.saving || widget.refreshing != null;
    final owners = review.byMember([...?ui.peerRows, ...?ui.ownRows]);
    final members = review.members.toSet();
    final peers = owners.where((o) => members.contains(o.jid));
    final ready = peers.where((o) => o.ready > 0).length;
    final total = peers.length;
    final canSend =
        !busy &&
        ui.peerError == null &&
        ready > 0 &&
        !owners.any((o) => o.undecided) &&
        review.unavailableDecisions.keys.every(
          (target) => owners.any(
            (o) => o.jid == target.jid && o.devices[target.device]?.row != null,
          ),
        ) &&
        owners.every(
          (o) =>
              review.available[o.jid]?.every(
                (id) =>
                    o.devices[id]?.row != null && o.devices[id]?.issue == null,
              ) ??
              true,
        ) &&
        peers.every(
          (o) => o.devices.isNotEmpty || review.keyless.contains(o.jid),
        );
    final ordinary = review.issues.values.any((i) => i != KeyIssue.security);
    final retry = widget.refresh;
    final children = <Widget Function()>[];
    for (final member in owners) {
      final jid = member.jid;
      final own = jid == ui.ownJid;
      final added = review.added.contains(jid);
      final collapsible = own || review.group;
      final expanded =
          !collapsible || (_expanded[jid] ?? (added || member.needsAttention));
      final count = member.devices.length;
      final retryOwner = retry != null && !busy ? () => retry(jid) : null;
      children.add(
        () => ExpressiveCard(
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          padding: EdgeInsets.zero,
          child: ListTile(
            title: Text(own ? l.keyOtherDevices : jid),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (added) StatusLabel(l.newEncryptionRecipient),
                if (count > 0) Text(l.keyDeviceCount(member.ready, count)),
                if (widget.refreshing == jid) const LinearProgressIndicator(),
              ],
            ),
            trailing: collapsible
                ? Icon(expanded ? Icons.expand_less : Icons.expand_more)
                : null,
            onTap: collapsible
                ? () => setState(() => _expanded[jid] = !expanded)
                : null,
          ),
        ),
      );
      if (!expanded) continue;
      void addDevice(Widget Function() build) => children.add(
        () => ExpressiveCard(
          margin: const EdgeInsets.fromLTRB(12, 2, 12, 0),
          padding: EdgeInsets.zero,
          child: IgnorePointer(ignoring: busy, child: build()),
        ),
      );
      if (member.listIssue case final issue?) {
        addDevice(
          () => DeviceIssue(
            track: review.track,
            device: null,
            issue: issue,
            retry: retryOwner,
            copy: widget.copy,
          ),
        );
      }
      for (final entry in member.devices.entries) {
        final (:row, :issue) = entry.value;
        addDevice(() {
          final decision =
              row != null &&
              review.unavailableDecisions.containsKey(row.target);
          if (issue == null ||
              (decision && !review.issues.containsKey(row.target))) {
            return widget.trustRow(row!);
          }
          return DeviceIssue(
            track: review.track,
            device: entry.key,
            row: row,
            trustRow: decision ? widget.trustRow(row) : null,
            issue: issue,
            retry: retryOwner,
            copy: widget.copy,
          );
        });
      }
    }
    return ExpressiveScaffold(
      standalone: true,
      title: l.keyReviewTitle,
      body: Column(
        children: [
          if (busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.only(bottom: 12),
              itemCount: children.length + 1,
              itemBuilder: (_, index) {
                if (index != 0) return children[index - 1]();
                if (ui.peerLoading ||
                    (ui.peerError == null &&
                        ready > 0 &&
                        !review.group &&
                        review.issues.isEmpty)) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: Text(
                    ui.peerError != null
                        ? l.peerFingerprintsLoadFailed
                        : ready == 0
                        ? l.keyNoRecipients
                        : review.group
                        ? l.keyMemberCount(ready, total)
                        : l.keySkipHint,
                  ),
                );
              },
            ),
          ),
          if (ordinary && ready > 0)
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l.keyRemember),
              value: _remember,
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      _remember = v ?? false;
                      review.choices?.remember = _remember;
                    }),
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
                        : () => DesktopWindows.finish(context, false),
                    child: Text(l.cancel),
                  ),
                  if (ordinary && retry != null)
                    TextButton(
                      onPressed: busy ? null : () => retry(null),
                      child: Text(l.keyRetry),
                    ),
                  FilledButton(
                    onPressed: canSend
                        ? () => widget.confirm(ordinary && _remember)
                        : null,
                    child: Text(busy ? l.fetchingKeys : l.keyContinue),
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
