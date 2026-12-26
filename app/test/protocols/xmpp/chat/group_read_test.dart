// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';

Occupant member(String nick, String jid) => Occupant(
  nick: nick,
  affiliation: 'member',
  role: 'participant',
  realJid: jid,
);

void main() {
  test('one receipt per real member JID, excluding ourselves', () {
    final members = groupReadMembers(
      occupants: [
        member('me', 'me@example.org'),
        member('ada', 'Ada@Example.org'),
        member('ada mobile', 'ada@example.org'),
        member('bob', 'bob@example.org'),
        const Occupant(
          nick: 'anon',
          affiliation: 'member',
          role: 'participant',
        ),
        const Occupant(
          nick: 'guest',
          affiliation: 'none',
          role: 'visitor',
          realJid: 'guest@example.org',
        ),
      ],
      selfNick: 'me',
      selfBareJid: 'me@example.org',
    );
    expect(members.keys, ['ada@example.org', 'bob@example.org']);
    expect(members.values.map((o) => o.nick), ['ada', 'bob']);
  });

  test('read-by json round trips and ignores junk', () {
    expect(decodeReadBy(''), isEmpty);
    expect(decodeReadBy('not json'), isEmpty);
    expect(decodeReadBy(encodeReadBy({'b@x.org', 'a@x.org'})), {
      'a@x.org',
      'b@x.org',
    });
  });
}
