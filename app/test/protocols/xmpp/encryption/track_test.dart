// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' show ExplicitEncryptionType;

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/eme.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

void main() {
  group('EME namespace mapping', () {
    test('no declaration means plaintext', () {
      expect(Track.fromEme(null), Track.none);
    });

    test('our post-quantum namespace maps to PQ OMEMO2', () {
      expect(Track.fromEme(ExplicitEncryptionType.pomemo0), Track.pqOmemo);
      expect(Track.pqOmemo.emeNamespace, 'urn:monocles:omemo-pq:1');
    });

    test('every OMEMO spelling maps to OM', () {
      // `omemo` is the namespace Conversations and Signal actually send; the
      // other two are the XEP-0384 spellings. Missing any of them would
      // label a real client's encrypted messages as unencrypted.
      expect(Track.fromEme(ExplicitEncryptionType.omemo), Track.omemo);
      expect(Track.fromEme(ExplicitEncryptionType.omemo1), Track.omemo);
      expect(Track.fromEme(ExplicitEncryptionType.omemo2), Track.omemo);
    });

    test('a namespace we cannot read is not mislabelled as plaintext', () {
      // Claiming "NO" for an OTR message would tell the user their message
      // was readable by anyone, which is the opposite of the truth.
      for (final foreign in [
        ExplicitEncryptionType.otr,
        ExplicitEncryptionType.legacyOpenPGP,
        ExplicitEncryptionType.openPGP,
        ExplicitEncryptionType.unknown,
      ]) {
        expect(Track.fromEme(foreign), isNull, reason: '$foreign');
      }
    });
  });

  group('outgoing EME element', () {
    test('carries the namespace of the track it was given', () {
      final xml = const EmeData(
        Track.pqOmemo,
        name: 'PQ OMEMO2',
      ).toXML().toXml();
      expect(xml, contains('urn:xmpp:eme:0'));
      expect(xml, contains('urn:monocles:omemo-pq:1'));
      expect(xml, contains('PQ OMEMO2'));
    });

    test('standard uses the namespace real clients send', () {
      final xml = const EmeData(Track.omemo).toXML().toXml();
      expect(xml, contains('eu.siacs.conversations.axolotl'));
    });

    test('the name is optional', () {
      final xml = const EmeData(Track.omemo).toXML().toXml();
      expect(xml, isNot(contains('name=')));
    });

    test('declaring encryption on a plaintext message is rejected', () {
      // A <encryption/> element with no namespace reads as a claim we cannot
      // back up, so this has to be impossible rather than merely discouraged.
      expect(() => EmeData(Track.none), throwsA(isA<AssertionError>()));
    });
  });

  group('stored tokens', () {
    test('XMPP security labels identify the track independently of trust', () {
      expect(EncModeToken.none.security.label, 'NO');
      expect(
        EncModeToken.of(
          Track.omemo,
          trust: FingerprintTrust.verified,
        ).security.label,
        'OM',
      );
      expect(
        EncModeToken.of(
          Track.pqOmemo,
          trust: FingerprintTrust.untrusted,
        ).security.label,
        'PQ',
      );
    });

    test('the vocabulary is closed and lossless', () {
      for (final token in EncModeToken.values) {
        expect(EncModeToken.parse(token.wire), token);
      }
    });

    test('the column and the per-chat setting use one spelling', () {
      for (final token in EncModeToken.values) {
        final track = token.track;
        if (track != null) expect(token.wire, track.stored);
      }
    });

    test('an unrecognised value falls back to none rather than throwing', () {
      expect(EncModeToken.parse(null), EncModeToken.none);
      expect(EncModeToken.parse('something-else'), EncModeToken.none);
      expect(EncModeToken.parse(''), EncModeToken.none);
    });

    test('error is a condition, not a track', () {
      expect(EncModeToken.error.track, isNull);
      expect(EncModeToken.none.track, Track.none);
      expect(EncModeToken.omemo.track, Track.omemo);
      expect(EncModeToken.pqOmemo.track, Track.pqOmemo);
    });

    test('Gajim: outgoing encrypted is always Verified', () {
      expect(
        EncModeToken.forOutgoing(Track.omemo).trust,
        FingerprintTrust.verified,
      );
      expect(
        EncModeToken.forOutgoing(Track.pqOmemo).trust,
        FingerprintTrust.verified,
      );
      expect(EncModeToken.forOutgoing(Track.none), EncModeToken.none);
    });
  });
}
