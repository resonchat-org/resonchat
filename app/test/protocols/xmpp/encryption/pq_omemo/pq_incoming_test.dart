// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Inbound PQ OMEMO handling.
//
// The failure this guards against is quiet: without a handler, a PQ message
// reaches the UI as the literal fallback body and nothing anywhere says the
// message failed. A delivery that looks like a delivery is the worst kind.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart' as pqo;
import 'package:xml/xml.dart';

import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_incoming.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_stanza.dart';

pqo.Omemo2EncryptedMessage _payload() => pqo.Omemo2EncryptedMessage(
  sid: 1,
  keysByJid: {
    'bob@example.org': [
      pqo.Omemo2Key(rid: 2, data: utf8.encode('wrap'), kex: false),
    ],
  },
  payload: utf8.encode('ciphertext'),
);

Stanza _pqMessage({String? id = 'm1', List<XMLNode> extra = const []}) =>
    Stanza.message(
      id: id,
      type: 'chat',
      children: [
        const MessageBodyData(pqo.omemo2FallbackBody).toXML(),
        PqEncryptedData(_payload()).toXml(),
        ...extra,
      ],
    );

/// SCE `<content>` children as the package hands them back.
PqIncomingResult _content(String body, [List<String> more = const []]) {
  final elements = [
    XmlDocument.parse('<body xmlns="jabber:client">$body</body>').rootElement,
    for (final m in more) XmlDocument.parse(m).rootElement,
  ];
  return PqIncomingResult.content(
    pqo.Omemo2SceContent(body: body, elements: elements),
  );
}

({PqIncomingManager manager, List<PqDecryptFailure> failures}) _manager(
  PqIncomingCallback decrypt,
) {
  final failures = <PqDecryptFailure>[];
  return (
    manager: PqIncomingManager(decrypt, failures.add),
    failures: failures,
  );
}

Future<StanzaHandlerData> _run(PqIncomingManager manager, Stanza stanza) {
  final handler = manager.getIncomingPreStanzaHandlers().single;
  final children = stanza.children;
  final state = StanzaHandlerData(
    false,
    false,
    stanza,
    TypedMap<StanzaHandlerExtension>(),
  );
  // The pipeline hands the handler the stanza it is currently working on;
  // mirror that here so `state.stanza` is what the test inspects.
  state.stanza = stanza.copyWith(children: children);
  return handler.callback(stanza, state);
}

void main() {
  group('handler registration', () {
    test('only claims the PQ namespace, not every <encrypted />', () {
      // OMEMO uses the same tag. Matching on tag alone would hand
      // standard OMEMO ciphertext to the PQ decryptor, which fails noisily
      // and looks like a key problem rather than a routing one.
      final m = _manager((_, _, _) async => _content('x')).manager;
      final handler = m.getIncomingPreStanzaHandlers().single;
      expect(handler.stanzaTag, 'message');
      expect(handler.tagName, 'encrypted');
      expect(handler.tagXmlns, pqo.omemo2Xmlns);
      expect(handler.tagXmlns, isNot(omemoXmlns));
    });
  });

  group('a message we can open', () {
    test('the plaintext replaces the fallback body', () async {
      final m = _manager((_, _, _) async => _content('the real message'))
          .manager;
      final state = await _run(m, _pqMessage());

      final bodies = state.stanza.findTags('body');
      expect(bodies, hasLength(1));
      expect(bodies.single.innerText(), 'the real message');
      expect(state.stanza.toXml(), isNot(contains(pqo.omemo2FallbackBody)));
    });

    test('the ciphertext is gone, so nothing downstream tries again', () async {
      final m = _manager((_, _, _) async => _content('hi')).manager;
      final state = await _run(m, _pqMessage());
      expect(state.stanza.children.where((c) => c.tag == 'encrypted'), isEmpty);
    });

    test('SCE content elements reach the stanza (reply, peertrans)', () async {
      final m = _manager(
        (_, _, _) async => _content('Good morning', [
          "<reply xmlns='urn:xmpp:reply:0' id='orig'/>",
          "<peertrans xmlns='urn:resonchat:peertrans:0' priority='3'/>",
        ]),
      ).manager;
      final state = await _run(m, _pqMessage());
      expect(
        state.stanza
            .firstTag('reply', xmlns: 'urn:xmpp:reply:0')
            ?.attributes['id'],
        'orig',
      );
      expect(
        state.stanza.firstTag('peertrans', xmlns: 'urn:resonchat:peertrans:0'),
        isNotNull,
      );
    });

    test('outer content elements are dropped (monocles)', () async {
      // Only the SCE envelope is authenticated; an outer <reply/> or
      // <replace/> could have been added by anyone on the way.
      final m = _manager((_, _, _) async => _content('hi')).manager;
      final state = await _run(
        m,
        _pqMessage(
          extra: [
            XMLNode.xmlns(
              tag: 'replace',
              xmlns: 'urn:xmpp:message-correct:0',
              attributes: {'id': 'forged'},
            ),
            XMLNode.xmlns(tag: 'request', xmlns: 'urn:xmpp:receipts'),
          ],
        ),
      );
      expect(state.stanza.firstTag('replace'), isNull);
      // Outer receipt requests are what monocles answers.
      expect(
        state.stanza.firstTag('request', xmlns: 'urn:xmpp:receipts'),
        isNotNull,
      );
    });

    test(
      'it is marked encrypted, so carbons are not mistaken for failures',
      () async {
        final m = _manager((_, _, _) async => _content('hi')).manager;
        final state = await _run(m, _pqMessage());
        expect(state.encrypted, isTrue);
        expect(state.authenticated, isTrue);
      },
    );

    test('inner control events replace unauthenticated outer copies', () async {
      final m = _manager(
        (_, _, _) async => _content('', [
          "<displayed xmlns='urn:xmpp:chat-markers:0' id='inner'/>",
          "<received xmlns='urn:xmpp:receipts' id='inner'/>",
          "<composing xmlns='http://jabber.org/protocol/chatstates'/>",
          "<reactions xmlns='urn:xmpp:reactions:0' id='inner'><reaction>👍</reaction></reactions>",
          "<retract xmlns='urn:xmpp:message-retract:1' id='inner'/>",
        ]),
      ).manager;
      final state = await _run(
        m,
        _pqMessage(
          extra: [
            XMLNode.xmlns(
              tag: 'displayed',
              xmlns: chatMarkersXmlns,
              attributes: {'id': 'outer'},
            ),
            XMLNode.xmlns(
              tag: 'received',
              xmlns: deliveryXmlns,
              attributes: {'id': 'outer'},
            ),
            XMLNode.xmlns(tag: 'composing', xmlns: chatStateXmlns),
            XMLNode.xmlns(
              tag: 'reactions',
              xmlns: messageReactionsXmlns,
              attributes: {'id': 'outer'},
            ),
            XMLNode.xmlns(
              tag: 'retract',
              xmlns: messageRetractionXmlns,
              attributes: {'id': 'outer'},
            ),
          ],
        ),
      );
      expect(state.authenticated, isTrue);
      expect(
        state.stanza.findTags('displayed').map((e) => e.attributes['id']),
        ['inner'],
      );
      expect(state.stanza.findTags('received').map((e) => e.attributes['id']), [
        'inner',
      ]);
      expect(state.stanza.findTags('composing'), hasLength(1));
      expect(
        state.stanza.findTags('reactions').map((e) => e.attributes['id']),
        ['inner'],
      );
      expect(state.stanza.findTags('retract').map((e) => e.attributes['id']), [
        'inner',
      ]);
    });

    test('the stanza id is carried through', () async {
      // Without the id a delivery receipt or a carbon cannot be matched back
      // to the stored row.
      final m = _manager((_, _, _) async => _content('x')).manager;
      final state = await _run(m, _pqMessage(id: 'abc-123'));
      expect(state.stanza.attributes['id'], 'abc-123');
    });

    test('a live 1:1 stanza is reported live', () async {
      bool? seen;
      final m = _manager((_, _, live) async {
        seen = live;
        return _content('x');
      }).manager;
      await _run(m, _pqMessage());
      expect(seen, isTrue);
    });

    test('offline delay is visible before the normal delay handler', () async {
      final sent = DateTime.utc(2026, 2, 3);
      DateTime? stamp;
      bool? live;
      final m = _manager((_, timestamp, isLive) async {
        stamp = timestamp;
        live = isLive;
        return _content('offline');
      }).manager;
      await _run(
        m,
        _pqMessage(
          extra: [
            XMLNode.xmlns(
              tag: 'delay',
              xmlns: delayedDeliveryXmlns,
              attributes: {'stamp': sent.toIso8601String()},
            ),
          ],
        ),
      );
      expect(stamp, sent);
      expect(live, isFalse);
    });
  });

  group('nothing to show', () {
    test('an ignored message leaves no bubble and no error', () async {
      final m = _manager((_, _, _) async => const PqIncomingResult.ignore());
      final state = await _run(m.manager, _pqMessage());
      expect(state.stanza.firstTag('body'), isNull);
      expect(state.encryptionError, isNull);
      expect(state.authenticated, isFalse);
      expect(m.failures, isEmpty);
    });

    test('an empty SCE body does not become a bubble', () async {
      final m = _manager((_, _, _) async => _content('')).manager;
      final state = await _run(m, _pqMessage());
      expect(state.stanza.firstTag('body'), isNull);
    });
  });

  group('a message we cannot open', () {
    test('reports decryption failure and removes the fallback body', () async {
      final m = _manager((_, _, _) async => throw StateError('bad key'));
      final state = await _run(m.manager, _pqMessage(id: 'abc-123'));
      expect(state.encrypted, isFalse);
      expect(state.encryptionError, same(m.failures.single));
      expect(state.stanza.firstTag('body'), isNull);
      expect(m.failures, hasLength(1));
      expect(m.failures.single.stanzaId, 'abc-123');
      expect(m.failures.single.reason, contains('bad key'));
    });

    test('a stanza without a body never reports a failure', () async {
      // monocles: only content messages (with the fallback body) surface
      // decryption errors; key transports and heartbeats stay silent.
      final m = _manager((_, _, _) async => throw StateError('bad key'));
      final state = await _run(
        m.manager,
        Stanza.message(
          id: 'kt',
          type: 'chat',
          children: [PqEncryptedData(_payload()).toXml()],
        ),
      );
      expect(state.encryptionError, isNull);
      expect(m.failures, isEmpty);
    });
  });
}
