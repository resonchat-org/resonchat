// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Encryption info page: fingerprints users compare in person, and per-device
// trust (Gajim CryptoTrustManager). Four stored levels exist; the set-trust
// menu offers only Verified / Blind / Untrusted — Undecided is automatic
// (new device when blind-trust is off), never a menu choice.

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/security/xmpp/fingerprint_box.dart';
import 'package:resonchat/ui_features/security/xmpp/fingerprint_trust_tile.dart';
import 'package:resonchat/ui_features/security/xmpp/security_viewmodel.dart';

class SecurityPage extends ConsumerStatefulWidget {
  const SecurityPage({super.key, required this.chatJid});

  final String chatJid;

  @override
  ConsumerState<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends ConsumerState<SecurityPage> {
  Future<void> _copyFingerprint(String? fp) async {
    if (fp == null || fp.isEmpty) return;
    await Clipboard.setData(
      ClipboardData(text: fp.replaceAll(RegExp(r'\s+'), '').toLowerCase()),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
  }

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final ui = ref.watch(securityViewModelProvider(widget.chatJid));

    return ExpressiveScaffold(
      title: l10n.encryption,
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          ExpressiveSectionLabel(l10n.devices, icon: Icons.devices_outlined),
          ExpressiveEntrance(
            child: ExpressiveGroup(
              children: [
                ListTile(
                  leading: const ExpressiveIconBadge(
                    icon: Icons.smartphone_outlined,
                  ),
                  title: Text(l10n.thisDeviceId('${ui.deviceId ?? '—'}')),
                  subtitle: Text(l10n.deviceCountedForCarbons),
                ),
              ],
            ),
          ),

          ExpressiveSectionLabel(
            l10n.verifyIdentity,
            icon: Icons.verified_user_outlined,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 2, 24, 8),
            child: Text(
              l10n.verifyIdentityIntro,
              style: context.appText.helper,
            ),
          ),
          if (ui.hybridFingerprint != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 6),
              child: Text(
                l10n.omemoFingerprint(l10n.pqOmemoName),
                style: context.appText.caption,
              ),
            ),
            ExpressiveCard(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              padding: const EdgeInsets.all(12),
              child: FingerprintBox(
                fingerprint: ui.hybridFingerprint!,
                onCopy: () => _copyFingerprint(ui.hybridFingerprint),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (ui.legacyFingerprint != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 6),
              child: Text(
                l10n.omemoFingerprint(l10n.legacyOmemoName),
                style: context.appText.caption,
              ),
            ),
            ExpressiveCard(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              padding: const EdgeInsets.all(12),
              child: FingerprintBox(
                fingerprint: ui.legacyFingerprint!,
                onCopy: () => _copyFingerprint(ui.legacyFingerprint),
              ),
            ),
          ],

          ExpressiveSectionLabel(
            l10n.theirFingerprints,
            icon: Icons.fingerprint,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              l10n.theirFingerprintsIntro,
              style: context.appText.helper,
            ),
          ),
          if (ui.peerLoading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (ui.peerError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                l10n.peerFingerprintsLoadFailed,
                style: TextStyle(color: tg.danger),
              ),
            )
          else if ((ui.peerRows ?? const []).isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                l10n.noPeerFingerprintsYet,
                style: context.appText.helper,
              ),
            )
          else
            ExpressiveEntrance(
              child: ExpressiveGroup(
                dividers: true,
                children: [
                  for (final row in ui.peerRows!)
                    FingerprintTrustTile(
                      row: row,
                      showPeerJid: ui.isGroup,
                      onCopy: () => _copyFingerprint(row.shownFingerprint),
                      onTrustChanged: (v) => ref
                          .read(
                            securityViewModelProvider(widget.chatJid).notifier,
                          )
                          .setPeerTrust(row, v),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
