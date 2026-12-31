// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show XmppUri, XmppUriQuerytype;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/account_share_uri.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/navigation/shared_draft.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/room/join_room_sheet.dart';

Future<XmppSession?> _selectAccount(
  BuildContext context,
  String? accountId,
) async {
  final sessions = [
    for (final account in accountsReadyForActions(protocol: ProtocolId.xmpp))
      if (accountId == null || accountId == account.id)
        ?accountHub.xmppSession(account.id),
  ];
  if (sessions.isEmpty) {
    AppNotice.of(context).error(context.l10n.noAccountReady);
    return null;
  }
  if (sessions.length == 1) return sessions.single;
  return showAdaptiveForm<XmppSession>(
    context: context,
    builder: (context) => AdaptiveDialog(
      title: Text(context.l10n.account),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final session in sessions)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, session),
              child: Text(session.account.userId),
            ),
        ],
      ),
    ),
  );
}

/// Limit the decoded message to 64 KiB in UTF-8, without trimming it.
const _maxXmppUriBodyBytes = 64 * 1024;

String? xmppUriBody(XmppUri uri) {
  if (uri.knownQuerytype != XmppUriQuerytype.message) return null;
  final body = uri.body;
  // Bound the size before allocating the encoded form for non-ASCII text.
  if (body == null ||
      body.isEmpty ||
      body.length > _maxXmppUriBodyBytes ||
      utf8.encode(body).length > _maxXmppUriBodyBytes) {
    return null;
  }
  return body;
}

/// Gajim `MainWindow.open_xmpp_iri`: `join` / `roster` / `message`|`""`.
///
/// When the IRI carries `omemo-sid-*` fingerprints (Conversations share URI),
/// ask whether to mark them [FingerprintTrust.verified]; skip keeps the
/// usual new-device default.
Future<void> handleXmppUri(
  BuildContext context,
  XmppUri uri, {
  String? accountId,
}) async {
  final kind = uri.knownQuerytype;
  if (kind == null) return;

  final session = await _selectAccount(context, accountId);
  if (session == null || !context.mounted) return;
  final effectiveAccount = session.account.id;
  if (!identical(accountHub.session(effectiveAccount), session)) return;
  final bare = uri.jid.toString();
  final fingerprints = parseOmemoSidFingerprints(uri.params);
  final pqFingerprints = parseOmemoPqFingerprints(uri.params);
  final body = xmppUriBody(uri);
  if (fingerprints.isNotEmpty || pqFingerprints.isNotEmpty) {
    final markVerified = await _promptVerifyOmemoFingerprints(
      context,
      bare,
      fingerprints,
      pqFingerprints: pqFingerprints,
    );
    if (!context.mounted ||
        !identical(accountHub.session(effectiveAccount), session)) {
      return;
    }
    if (markVerified == true) {
      await _applyVerifiedOmemoFingerprints(
        bare,
        fingerprints,
        accountId: effectiveAccount,
      );
      await _applyVerifiedOmemoPqFingerprints(
        bare,
        pqFingerprints,
        accountId: effectiveAccount,
      );
      if (!context.mounted) return;
    }
  }

  switch (kind) {
    case XmppUriQuerytype.join:
      final existing = await session.db.conversationsDao.getChat(bare);
      if (!context.mounted) return;
      if (existing != null && existing.isGroup) {
        openChat(
          context,
          ChatRef(accountId: session.account.id, conversationId: bare).key,
        );
        return;
      }
      await showJoinRoomSheet(
        context,
        initialRoomJid: bare,
        accountId: effectiveAccount,
      );

    case XmppUriQuerytype.message:
    case XmppUriQuerytype.none:
    case XmppUriQuerytype.roster:
      await _startChatFromUri(context, session, bare, body: body);
  }
}

/// Returns true when the user chose Verified; false/null → leave default trust.
Future<bool?> _promptVerifyOmemoFingerprints(
  BuildContext context,
  String bare,
  List<OmemoSidFingerprint> fingerprints, {
  List<OmemoPqUriFingerprint> pqFingerprints = const [],
}) {
  final l10n = context.l10n;
  final pretty = <String>[
    for (final f in fingerprints)
      formatFingerprint(fingerprintForTrustStore(f.fingerprint)),
    for (final f in pqFingerprints)
      formatFingerprint(f.hybrid ?? fingerprintForTrustStore(f.classical)),
  ].join('\n\n');
  return showAdaptiveForm<bool>(
    context: context,
    builder: (ctx) => AdaptiveDialog(
      title: Text(l10n.verifyOmemoKeysTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.verifyOmemoKeysBody(bare)),
            const SizedBox(height: 12),
            SelectableText(
              pretty,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l10n.skipVerifyFingerprint),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l10n.markFingerprintVerified),
        ),
      ],
    ),
  );
}

Future<void> _applyVerifiedOmemoFingerprints(
  String bare,
  List<OmemoSidFingerprint> fingerprints, {
  required String accountId,
}) async {
  final xmpp = accountHub.xmppSession(accountId)?.xmpp;
  if (xmpp == null) return;
  for (final item in fingerprints) {
    final fp = fingerprintForTrustStore(item.fingerprint);
    await xmpp.fingerprints.setTrust(
      bareJid: bare,
      fingerprint: fp,
      trust: FingerprintTrust.verified,
    );
  }
}

/// monocles `verifyFingerprints` for `omemo-pq` entries: a hybrid
/// fingerprint must match the pinned PQ identity or the device's bundle
/// (which re-pins it — the only out-of-band input allowed to replace a pin);
/// a mismatch verifies nothing.
Future<void> _applyVerifiedOmemoPqFingerprints(
  String bare,
  List<OmemoPqUriFingerprint> fingerprints, {
  required String accountId,
}) async {
  final xmpp = accountHub.xmppSession(accountId)?.xmpp;
  final pq = xmpp?.pqOmemo;
  if (pq == null || fingerprints.isEmpty) return;
  for (final item in fingerprints) {
    try {
      await pq.verifyUriFingerprint(
        owner: bare,
        classical: fingerprintForTrustStore(item.classical),
        deviceId: item.deviceId,
        hybrid: item.hybrid,
      );
    } catch (_) {
      // Offline / bad bundle: the entry stays unverified.
    }
  }
}

Future<void> _startChatFromUri(
  BuildContext context,
  XmppSession session,
  String bare, {
  String? body,
}) async {
  final accountId = session.account.id;
  final hub = accountHub;
  final result = await session.contacts.startChat(bare);
  // Resolving a JID may involve discovery and roster requests. A new session
  // under the same local account ID does not own the previous user's intent.
  if (!context.mounted || !identical(hub.session(accountId), session)) return;
  final chatKey = result.chatKey;
  if (result.isRoom && chatKey == null) {
    final room = result.roomId ?? bare;
    await showJoinRoomSheet(
      context,
      initialRoomJid: room,
      accountId: accountId,
    );
    return;
  }
  final expected = ChatRef(accountId: accountId, conversationId: bare);
  if (result.invalidAddress || chatKey == null || chatKey != expected.key) {
    AppNotice.of(context).error(context.l10n.invalidJid);
    return;
  }
  openChat(context, chatKey);
  if (!result.isRoom && body != null) {
    queueSharedDraft(
      SharedDraft(
        key: chatKey,
        text: body,
        files: const [],
        source: SharedDraftSource.xmppUri,
      ),
      invalidateOn: hub.sessionChanges.where(
        (_) => !identical(hub.session(accountId), session),
      ),
    );
  }
}
