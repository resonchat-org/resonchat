// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show VCard4, XMLNode;
import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/roster/vcard.dart';
import 'package:resonchat/protocols/xmpp/roster/vcard4.dart';

void main() {
  test(
    'fills missing vCard4 fields from vCard-temp and keeps status separate',
    () {
      final legacy = parseVCardResponse("""
      <vCard xmlns='vcard-temp'>
        <FN>Old</FN><NOTE>Busy</NOTE><DESC>About</DESC>
        <EMAIL><USERID>old@test</USERID></EMAIL>
      </vCard>""");
      final card = mergeVCard4(
        VCard4(
          XMLNode.fromString("""
      <vcard xmlns='urn:ietf:params:xml:ns:vcard-4.0'>
        <fn><text>New</text></fn>
        <tz><text>Asia/Shanghai</text></tz>
        <note><text>Public bio</text></note>
      </vcard>"""),
        ),
        legacy,
      );
      expect(card.formattedName, 'New');
      expect(card.note, 'Public bio');
      expect(card.status, 'Busy');
      expect(card.email, 'old@test');
      expect(card.timeZone, 'Asia/Shanghai');
    },
  );
}
