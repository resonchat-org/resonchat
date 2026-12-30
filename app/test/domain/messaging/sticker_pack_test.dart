// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/sticker_pack.dart';

import 'sticker_pack_fixture.dart';

void main() {
  group('a pack URI', () {
    test('is the XEP example verbatim', () {
      // The one fixture that proves the parser is a parser and not a guess: this
      // is the URI in XEP-0449 §4.6, including the escaped `+`.
      final parsed = parsePackUri(examplePackUri);
      expect(parsed, isNotNull);
      expect(parsed!.publisher, 'romeo@montague.lit');
      expect(parsed.node, 'urn:xmpp:stickers:0');
      expect(parsed.itemId, examplePackItemId);
      expect(parsed.uri, examplePackUri);

      final built = buildPackUri(
        publisher: 'romeo@montague.lit',
        itemId: examplePackItemId,
      );
      expect(built, examplePackUri);
    });

    test('malformed input is null, and nothing throws', () {
      // The worst case is a send box: these strings arrive from another client
      // and get pasted by a person. None of them may become an exception.
      final hostile = <String>[
        '',
        'x',
        'xmpp:',
        'not a uri at all',
        'https://cdn.example/pack.png',
        'urn:xmpp:stickers:0',
        // The older draft spelling: refused on purpose, because it puts the
        // publisher somewhere the real form does not.
        'urn:xmpp:sticker:0:$examplePackItemId@montague.lit',
        examplePackUri.replaceFirst('?pubsub;', '?query;pubsub;'),
        // No pubsub action.
        'xmpp:romeo@montague.lit',
        'xmpp:romeo@montague.lit?message;body=hi',
        // Empty and doubled localparts.
        'xmpp:@montague.lit?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=$examplePackItemId',
        'xmpp:romeo@@montague.lit?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=$examplePackItemId',
        // A different action on the same node: a create or a retract says
        // something else about the node entirely.
        'xmpp:romeo@montague.lit?pubsub;action=create;node=urn:xmpp:stickers:0;item=$examplePackItemId',
        // Missing half the identity.
        'xmpp:romeo@montague.lit?pubsub;action=retrieve;node=urn:xmpp:stickers:0',
        'xmpp:romeo@montague.lit?pubsub;action=retrieve;item=$examplePackItemId',
        // A `%` that is not an escape. Nothing here decodes, and nothing may
        // throw either.
        'xmpp:romeo@montague.lit?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=%ZZ',
        // An item id long enough to be an attempt at something.
        'xmpp:romeo@montague.lit?pubsub;action=retrieve;node=urn:xmpp:stickers:0;item=${'A' * 4000}',
        // A newline, which is also how a log line gets forged.
        'xmpp:romeo@montague.lit?pubsub;action=retrieve;node=urn:xmpp:stickers:0\n;item=$examplePackItemId',
        List<String>.filled(400, 'x').join(),
      ];
      for (final raw in hostile) {
        expect(parsePackUri(raw), isNull, reason: raw);
      }
    });

    test('tolerates whitespace around a pasted URI', () {
      // The stated reason this parser is lenient at all: the string arrives in a
      // send box, and the space after it is the user's typing, not an attack.
      expect(parsePackUri('  $examplePackUri \n')!.itemId, examplePackItemId);
    });

    test('drops a resource so one pack has one URI', () {
      // The pack lives on the bare JID's node, so keeping the resource would
      // give the same pack two URIs that do not compare equal.
      final parsed = parsePackUri(
        'xmpp:romeo@montague.lit/pda?pubsub;action=retrieve;'
        'node=urn:xmpp:stickers:0;item=$examplePackItemId',
      );
      expect(parsed!.publisher, 'romeo@montague.lit');
      expect(parsed.uri, examplePackUri);
    });

    test('ignores keys from a client newer than this one', () {
      final parsed = parsePackUri(
        'xmpp:romeo@montague.lit?pubsub;action=retrieve;max-age=60;'
        'node=urn:xmpp:stickers:0;item=$examplePackItemId;something-new=1',
      );
      expect(parsed!.publisher, 'romeo@montague.lit');
      expect(parsed.itemId, examplePackItemId);
    });

    test('accepts a pack on a service node, not just a PEP one', () {
      // XEP-0060 allows a pack on a general pubsub service, and refusing one
      // because its owner looks unusual is not this file's business.
      final parsed = parsePackUri(
        'xmpp:pubsub.shakespeare.lit?pubsub;action=retrieve;'
        'node=stickers;item=$examplePackItemId',
      );
      expect(parsed!.publisher, 'pubsub.shakespeare.lit');
      expect(parsed.node, 'stickers');
    });

    test('the builder refuses what it cannot name', () {
      expect(buildPackUri(publisher: '', itemId: examplePackItemId), isNull);
      expect(
        buildPackUri(publisher: 'romeo@', itemId: examplePackItemId),
        isNull,
      );
      expect(
        buildPackUri(publisher: 'nonsense', itemId: examplePackItemId),
        isNull,
      );
      expect(buildPackUri(publisher: 'romeo@montague.lit', itemId: ''), isNull);
      // Long enough to pass a length rule, so what refuses it is the space: one
      // item id, not two readings of it.
      expect(
        buildPackUri(
          publisher: 'romeo@montague.lit',
          itemId: 'aaaaaaaaa aaaaaaaaa',
        ),
        isNull,
      );
      expect(
        buildPackUri(
          publisher: 'romeo@montague.lit',
          itemId: examplePackItemId,
          node: '  ',
        ),
        isNull,
      );
    });

    test('a pack remembers where it came from', () {
      final pack = StickerPack.fromUri(
        examplePackUri,
        name: 'Marsey the Cat',
        items: const [StickerItem(id: 'sticker-1')],
      );
      expect(pack, isNotNull);
      expect(pack!.publisher, 'romeo@montague.lit');
      expect(pack.location!.itemId, examplePackItemId);
      expect(pack.itemById('sticker-1'), isNotNull);
      expect(pack.itemById('nope'), isNull);
      expect(StickerPack.fromUri('nonsense'), isNull);
    });
  });

  group('the integrity field', () {
    test('accepts both algorithms the XEP uses', () {
      expect(exampleSha1.isWellFormed, isTrue);
      expect(exampleSha256.isWellFormed, isTrue);
    });

    test('accepts hex as well as base64', () {
      // 64 hex digits is what a sha-256 looks like in hex; 40 would be a
      // truncated hash, which is refused below.
      expect(
        const StickerIntegrity(
          algorithm: 'sha-256',
          value:
              '0123456789abcdef0123456789abcdef'
              '0123456789abcdef0123456789abcdef',
        ).isWellFormed,
        isTrue,
      );
    });

    test('tolerates capitalisation and a wrapped element', () {
      // The same hash, written by a client that shout-cases the attribute and
      // pretty-prints the element. Refusing this would be refusing formatting.
      final shouted = StickerIntegrity(
        algorithm: 'SHA-256',
        value: ' ${exampleSha256.value}\n',
      );
      expect(shouted.isWellFormed, isTrue);
    });

    test('refuses a value it could not compare against', () {
      // A truncated hash is not a weak hash, it is no hash: there is nothing to
      // check a later fetch against.
      const truncated = StickerIntegrity(
        algorithm: 'sha-256',
        value: 'EpRv28DHHzFrE4zd+xaNpVb4',
      );
      expect(truncated.isWellFormed, isFalse);
      expect(
        const StickerIntegrity(
          algorithm: 'md5',
          value: 'deadbeef',
        ).isWellFormed,
        isFalse,
      );
      expect(
        const StickerIntegrity(algorithm: 'sha-1', value: '').isWellFormed,
        isFalse,
      );
    });
  });
}
