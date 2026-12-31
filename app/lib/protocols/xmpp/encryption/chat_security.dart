// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_service.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/own_fingerprints.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

/// Binds a trust review to the account and recipients that opened it.
class XmppChatSecurity {
  XmppChatSecurity(this.session, this.peer);
  final XmppSession session;
  final String peer;
  String get ownJid => session.account.userId.split('/').first;
  FingerprintService get fingerprints => session.xmpp.fingerprints;

  Future<
    ({
      int id,
      OwnFingerprints fps,
      bool isGroup,
      List<String> members,
      bool mutual,
    })?
  >
  load(SendReview? review) async {
    final store = session.xmpp.deviceStore;
    final om = session.xmpp.omemo;
    if (store == null || om == null) {
      return null;
    }
    final device = await om.getDevice();
    final id = await device.deviceId;
    final fps = await loadOwnFingerprints(
      legacyDevice: device,
      hybrid: session.xmpp.pqOmemo?.hybridFingerprint,
    );
    final chat = await session.db.conversationsDao.getChat(peer);
    final isGroup = review?.group ?? chat?.isGroup ?? false;
    final members = isGroup
        ? review?.members ?? await session.xmpp.encryptionMembers(peer)
        : const <String>[];
    final mutual = await session.db.contactsDao.allMutual(
      isGroup ? members : [peer],
    );
    return (
      id: id,
      fps: fps,
      isGroup: isGroup,
      members: members,
      mutual: mutual,
    );
  }

  Future<List<PeerFingerprintRow>> refresh(Set<String> owners) {
    for (final jid in owners) {
      session.xmpp.invalidateCapabilities(JID.fromString(jid));
    }
    return fingerprints.groupRows(
      owners.where((jid) => jid != ownJid).toList(),
    );
  }

  KeyIssues issues(Track track, List<String> members) =>
      session.xmpp.omemoPubSub?.failures.forOwners(track, {
        ...members,
        ownJid,
        peer,
      }) ??
      {};

  SendConsent consent(Track track) => SendConsent(session.db, peer, track);

  Future<void> commit(
    List<PeerFingerprintRow> changes,
    Track track,
    SendReview? remember,
  ) async {
    for (final row in changes) {
      await fingerprints.setTrust(
        bareJid: row.peerJid,
        fingerprint: row.fingerprint,
        trust: row.trust,
      );
    }
    if (remember != null) await consent(track).rememberIssues(remember.tokens);
  }
}
