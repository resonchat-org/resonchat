// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/calls.dart';

const _bundledSdp =
    'v=0\r\n'
    'a=group:BUNDLE 0 1\r\n'
    'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=mid:0\r\n'
    'a=ice-ufrag:abc\r\na=ice-pwd:password\r\n'
    'a=fingerprint:sha-256 AA:BB\r\na=setup:actpass\r\n'
    'a=rtpmap:111 opus/48000/2\r\n'
    'a=fmtp:111 minptime=10;useinbandfec=1\r\n'
    'a=ssrc:42 cname:audio\r\n'
    'a=candidate:1 1 udp 123 192.0.2.1 4300 typ host generation 0\r\n'
    'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=mid:1\r\n'
    'a=ice-ufrag:abc\r\na=ice-pwd:password\r\n'
    'a=fingerprint:sha-256 AA:BB\r\na=setup:actpass\r\n'
    'a=rtpmap:96 VP8/90000\r\n'
    'a=rtcp-fb:96 nack pli\r\n'
    'a=candidate:2 1 udp 123 192.0.2.1 4301 typ host generation 0\r\n';

XMLNode _content(String name, String media, {String description = ''}) =>
    XMLNode.xmlns(
      tag: 'content',
      xmlns: jingleNs,
      attributes: {'name': name, 'creator': 'initiator', 'senders': 'both'},
      children: [
        XMLNode.xmlns(
          tag: 'description',
          xmlns: rtpNs,
          attributes: {'media': media},
          children: [if (description.isNotEmpty) XMLNode(tag: 'payload-type')],
        ),
        XMLNode.xmlns(
          tag: 'transport',
          xmlns: iceNs,
          attributes: {'ufrag': 'abc', 'pwd': 'password'},
          children: [
            XMLNode.xmlns(
              tag: 'fingerprint',
              xmlns: dtlsNs,
              attributes: {'hash': 'sha-256', 'setup': 'actpass'},
              text: 'AA:BB',
            ),
          ],
        ),
      ],
    );

void main() {
  test('audio and video contents round trip through bundled Jingle', () {
    final nodes = JingleSdp.encode(_bundledSdp);
    expect(nodes.where((node) => node.tag == 'content'), hasLength(2));
    final decoded = JingleSdp.decode(XMLNode(tag: 'jingle', children: nodes));
    expect(decoded, contains('m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'));
    expect(decoded, contains('m=video 9 UDP/TLS/RTP/SAVPF 96\r\n'));
    expect(decoded, contains('a=mid:1\r\n'));
    expect(decoded, contains('a=rtpmap:96 VP8/90000\r\n'));
    expect(decoded, contains('a=rtcp-fb:96 nack pli\r\n'));
    expect(decoded, contains('a=group:BUNDLE 0 1\r\n'));
    expect(decoded, contains('a=ssrc:42 cname:audio\r\n'));
    expect(decoded, contains('candidate:2 1 udp 123'));
  });

  test(
    'ICE restart updates every bundled content and drops old candidates',
    () {
      final nodes = JingleSdp.encode(_bundledSdp);
      final decoded = JingleSdp.decode(XMLNode(tag: 'jingle', children: nodes));
      final restarted = JingleSdp.restartAll(decoded, [
        for (final name in ['0', '1'])
          XMLNode(
            tag: 'content',
            attributes: {'name': name},
            children: [
              XMLNode.xmlns(
                tag: 'transport',
                xmlns: iceNs,
                attributes: {'ufrag': 'next', 'pwd': 'newpwd'},
              ),
            ],
          ),
      ], setup: 'active');
      expect(restarted, isNot(contains('candidate:')));
      expect(restarted, contains('a=ice-ufrag:next\r\na=ice-pwd:newpwd'));
      expect(RegExp('a=setup:active').allMatches(restarted).length, 2);
    },
  );

  test('JMI proposal accepts audio plus video but rejects invalid media', () {
    XMLNode propose(List<String> media) => XMLNode.xmlns(
      tag: 'propose',
      xmlns: jmiNs,
      children: [
        for (final kind in media)
          XMLNode.xmlns(
            tag: 'description',
            xmlns: rtpNs,
            attributes: {'media': kind},
          ),
      ],
    );
    expect(jingleMediaSet(propose(['audio'])), {'audio'});
    expect(jingleMediaSet(propose(['audio', 'video'])), {'audio', 'video'});
    expect(jingleMediaSet(propose(['video'])), isNull);
    expect(jingleMediaSet(propose(['audio', 'audio'])), isNull);
    expect(jingleMediaSet(propose(['audio', 'screen'])), isNull);
  });

  test('session-initiate media must match one audio and optional video', () {
    expect(
      jingleMediaSet(
        XMLNode.xmlns(
          tag: 'jingle',
          xmlns: jingleNs,
          children: [_content('0', 'audio'), _content('1', 'video')],
        ),
      ),
      {'audio', 'video'},
    );
    expect(
      jingleMediaSet(
        XMLNode.xmlns(
          tag: 'jingle',
          xmlns: jingleNs,
          children: [_content('0', 'audio'), _content('0', 'video')],
        ),
      ),
      isNull,
    );
    expect(
      jingleMediaSet(
        XMLNode.xmlns(
          tag: 'jingle',
          xmlns: jingleNs,
          children: [_content('0', 'video')],
        ),
      ),
      isNull,
    );
  });

  test('Jingle advertises video capability', () {
    expect(JingleManager.features, containsAll([rtpAudioNs, rtpVideoNs]));
  });
}
