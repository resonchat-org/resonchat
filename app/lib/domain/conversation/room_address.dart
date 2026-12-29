// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

/// Random, pronounceable localpart shared by XMPP room JIDs and Matrix aliases.
/// Follows Conversations' `CryptoHelper.pronounceable`.
String pronounceableRoomLocalpart([Random? random]) {
  final rng = random ?? Random.secure();
  const vowels = 'aeiou';
  const consonants = 'bcdfghjklmnpqrstvwxyz';
  final length = 5 + rng.nextInt(4);
  var vowel = rng.nextBool();
  final out = StringBuffer();
  for (var i = 0; i < length; i++) {
    out.write(
      vowel
          ? vowels[rng.nextInt(vowels.length)]
          : consonants[rng.nextInt(consonants.length)],
    );
    vowel = !vowel;
  }
  return out.toString();
}
