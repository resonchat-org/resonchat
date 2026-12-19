// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Avatars (XEP-0084).
//
// Two things this file protects, both of which look like polish and are not:
//
//   * An avatar's identity is its *bytes*, so the cache key has to be a hash of
//     those bytes. Keying on anything derived from transport — the base64 text
//     with its line breaks, the item id a peer chose to send — makes a changed
//     avatar look unchanged.
//   * "No avatar" must not look like "this person hid their face". The
//     placeholder is a coloured initial, deterministically coloured per JID,
//     and the tests below say why each of those three properties is load-bearing.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/roster/avatar.dart';
import 'package:resonchat/ui/contact_avatar.dart';

void main() {
  test(
    'avatar identity is the SHA-1 hex digest of the original bytes',
    () async {
      final avatar = AvatarData(
        bytes: Uint8List.fromList(utf8.encode('hello')),
        mimeType: 'image/png',
      );
      expect(await avatar.hash, 'aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d');
    },
  );

  test(
    'avatar signatures distinguish supported formats from invalid headers',
    () {
      for (final (bytes, mime) in [
        ([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], 'image/png'),
        ([0xFF, 0xD8, 0xFF, 0xE0], 'image/jpeg'),
        (ascii.encode('GIF89a'), 'image/gif'),
        (ascii.encode('RIFF0000WEBP'), 'image/webp'),
        ([0x00, 0x01, 0x02], 'application/octet-stream'),
        ([0x89, 0x50], 'application/octet-stream'),
        (<int>[], 'application/octet-stream'),
      ]) {
        expect(sniffMimeType(bytes), mime, reason: '$bytes');
      }
    },
  );

  group('an occupant avatar', () {
    test('is the photo whose hash presence advertised', () async {
      // XEP-0153: the <photo> text is the SHA-1 of the image bytes.
      final face = Uint8List.fromList(utf8.encode('alice-face'));
      final hash = await AvatarData(bytes: face, mimeType: 'image/png').hash;
      expect(
        occupantAvatarAccepted(advertisedSha1: hash, photoSha1: hash),
        isTrue,
      );
      expect(
        occupantAvatarAccepted(
          advertisedSha1: hash.toUpperCase(),
          photoSha1: hash,
        ),
        isTrue,
      );
    });

    test('a room photo is not that occupant', () async {
      // The bug: an IQ addressed to the bare room returns the room vCard,
      // and that image was cached under room/nick. The hashes differ, so
      // the room photo must be refused.
      final room = Uint8List.fromList(utf8.encode('room-photo'));
      final face = Uint8List.fromList(utf8.encode('alice-face'));
      final roomHash = await AvatarData(
        bytes: room,
        mimeType: 'image/png',
      ).hash;
      final faceHash = await AvatarData(
        bytes: face,
        mimeType: 'image/png',
      ).hash;
      expect(
        occupantAvatarAccepted(advertisedSha1: faceHash, photoSha1: roomHash),
        isFalse,
      );
    });

    test('no advertised hash means no avatar, not a guess', () {
      // Empty <photo/> is "this occupant has no avatar". Querying anyway
      // is what fetched the room photo.
      expect(
        occupantAvatarAccepted(advertisedSha1: null, photoSha1: 'a' * 40),
        isFalse,
      );
      expect(
        occupantAvatarAccepted(advertisedSha1: '', photoSha1: 'a' * 40),
        isFalse,
      );
      expect(
        occupantAvatarAccepted(advertisedSha1: 'not-a-sha1', photoSha1: 'ab'),
        isFalse,
      );
    });
  });

  test('initials use the first letter across scripts before falling back to the JID', () {
    for (final (name, expected) in [
      ('Alex Chen', 'A'),
      ('404 Not Found', 'N'),
      ('张三', '张'),
      ('こんにちは', 'こ'),
      ('Привет', 'П'),
      ('العربية', 'ا'),
      ('', 'B'),
    ]) {
      expect(avatarInitial(name, 'bob@x.example'), expected, reason: name);
    }
    expect(avatarInitial('', ''), '?');
  });

  test('avatar tints are opaque and depend on the address', () {
    final bob = tintFor('bob@x.example', Colors.blue);
    expect(bob, tintFor('bob@x.example', Colors.red));
    expect(bob, isNot(tintFor('carol@x.example', Colors.blue)));
    expect(bob.a, 1);
  });
}
