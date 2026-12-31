// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show JID, StanzaId;
import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/chat/stanza_id.dart';

void main() {
  const room = 'room@conference.example';

  test('account archive groupchat is not the room archive', () {
    expect(
      groupchatOnAccountArchive(archiveBare: 'me@example.org', roomBare: room),
      isTrue,
    );
    expect(
      groupchatOnAccountArchive(archiveBare: room, roomBare: room),
      isFalse,
    );
  });

  String? resolve(
    List<StanzaId> ids, {
    bool mucArchive = false,
    String? resultId,
  }) => roomServerMessageId(
    mucArchive: mucArchive,
    archiveResultId: resultId,
    trustStanzaId: true,
    stanzaIds: ids,
    roomBare: room,
  );

  final issuer = JID.fromString(room);
  final first = StanzaId('first', issuer);
  final second = StanzaId('second', issuer);

  test('multiple stanza-ids from the room are ambiguous in any order', () {
    expect(resolve([first, second]), isNull);
    expect(resolve([second, first]), isNull);
    expect(resolve([first, first]), isNull);
  });

  test('only the bare room can assign its stanza-id', () {
    final occupant = StanzaId('occupant', JID.fromString('$room/nick'));
    final other = StanzaId('other', JID.fromString('other@conference.example'));
    expect(resolve([occupant]), isNull);
    expect(resolve([occupant, other, first, other]), 'first');
    expect(resolve([first, occupant]), 'first');
  });

  test('empty or blank room stanza-ids are not usable', () {
    for (final id in ['', '   ']) {
      expect(resolve([StanzaId(id, issuer)]), isNull);
    }
  });

  test('a room archive result takes precedence over ambiguous stanza-ids', () {
    expect(resolve([first, second], mucArchive: true, resultId: 'mam'), 'mam');
    expect(resolve([first, second], mucArchive: true), isNull);
    expect(resolve([first], mucArchive: true, resultId: ' '), 'first');
  });

  test('a MUC archive result id is the room stanza id', () {
    expect(
      roomServerMessageId(
        mucArchive: true,
        archiveResultId: 'result-1',
        trustStanzaId: false,
        stanzaIds: [StanzaId('spoofed', JID.fromString(room))],
        roomBare: room,
      ),
      'result-1',
    );
  });

  test('a live stanza-id counts only when the room advertises it', () {
    final ids = [StanzaId('live-1', JID.fromString(room))];
    expect(
      roomServerMessageId(
        mucArchive: false,
        archiveResultId: null,
        trustStanzaId: false,
        stanzaIds: ids,
        roomBare: room,
      ),
      isNull,
    );
    expect(
      roomServerMessageId(
        mucArchive: false,
        archiveResultId: null,
        trustStanzaId: true,
        stanzaIds: ids,
        roomBare: room,
      ),
      'live-1',
    );
    expect(
      roomServerMessageId(
        mucArchive: false,
        archiveResultId: null,
        trustStanzaId: true,
        stanzaIds: [
          StanzaId('nope', JID.fromString('other@conference.example')),
        ],
        roomBare: room,
      ),
      isNull,
    );
  });
}
