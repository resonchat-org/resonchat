// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Listens for a while and prints everything that arrives, decrypted or not.
//
// The mirror image of interop_send_test.dart: it proves the *other* half of
// interoperability — that a message produced by a real client reaches us and
// that we can open it. Both halves matter; only doing outbound would let a
// broken inbound path hide.
//
// Prints `INBOUND-DECODED:<text>` per decrypted message and
// `INBOUND-FAILED:<reason>` per one that could not be opened, plus a
// `TRACE:<raw>` line so a silence can be attributed to routing rather than
// decryption.

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/roster/roster_state.dart';
import 'package:resonchat/security/envelope_store_io.dart';
import 'package:resonchat/security/vault.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  installVault();
  setUpAll(Vault.instance.initialize);

  const jid = String.fromEnvironment('RESONCHAT_LISTEN_JID');
  const password = String.fromEnvironment('RESONCHAT_LISTEN_PASS');
  const peerJid = String.fromEnvironment('RESONCHAT_LISTEN_PEER');
  const seconds = int.fromEnvironment(
    'RESONCHAT_LISTEN_SECONDS',
    defaultValue: 150,
  );

  testWidgets('receive and decrypt whatever the peer sends', (tester) async {
    expect(jid, isNotEmpty, reason: 'pass RESONCHAT_LISTEN_JID');
    expect(peerJid, isNotEmpty, reason: 'pass RESONCHAT_LISTEN_PEER');

    Logger.root.level = Level.WARNING;

    final db = await openAccountDatabase(accountId: 'interop-listen');
    final xmpp = XmppService();
    try {
      final ok = await xmpp.connect(
        jid: jid,
        password: password,
        rosterState: DriftRosterStateManager(db),
      );
      // ignore: avoid_print
      print('connected=$ok ${xmpp.lastFailure ?? ''}');
      expect(ok, isTrue);

      xmpp.attachOmemoPubSub(OmemoPubSub(xmpp.pubsub!));
      final deviceId = await xmpp.ensureOmemoDevice();
      await xmpp.replenishPrekeys();
      // ignore: avoid_print
      print('device=$deviceId');
      await xmpp.subscribePeerPep(JID.fromString(peerJid));
      await xmpp.sendAvailablePresence();

      final decoded = <String>[];
      final failed = <String>[];
      xmpp.rawMessages.listen((t) {
        // ignore: avoid_print
        print('TRACE:$t');
      });
      xmpp.inbound.listen((m) {
        if (m.encryptionError != null) {
          failed.add('${m.from}: ${m.encryptionError}');
          // ignore: avoid_print
          print('INBOUND-FAILED:${m.from}: ${m.encryptionError}');
        } else if (m.body.isNotEmpty) {
          decoded.add(m.body);
          // ignore: avoid_print
          print('INBOUND-DECODED:${m.from}: ${m.body}');
        }
      });

      await Future<void>.delayed(Duration(seconds: seconds));

      // ignore: avoid_print
      print('SUMMARY decoded=${decoded.length} failed=${failed.length}');
    } finally {
      await xmpp.disconnect();
      await db.close();
    }
  });
}
