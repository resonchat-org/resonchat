// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/encryption/omemo_devices.dart';

void main() {
  test('legacy OMEMO keeps XEP-0424 metadata outside the encrypted body', () {
    expect(
      omemoKeepsOutside(
        XMLNode.xmlns(
          tag: 'retract',
          xmlns: messageRetractionXmlns,
          attributes: {'id': 'm1'},
        ),
      ),
      isTrue,
    );
    expect(
      omemoKeepsOutside(
        XMLNode.xmlns(
          tag: 'fallback',
          xmlns: fallbackIndicationXmlns,
          attributes: {'for': messageRetractionXmlns},
        ),
      ),
      isTrue,
    );
    // A reply fallback is handled by the vendor OMEMO manager, not here.
    expect(
      omemoKeepsOutside(
        XMLNode.xmlns(
          tag: 'fallback',
          xmlns: fallbackIndicationXmlns,
          attributes: {'for': replyXmlns},
        ),
      ),
      isFalse,
    );
    expect(omemoKeepsOutside(XMLNode(tag: 'body', text: 'hello')), isFalse);
  });
}
