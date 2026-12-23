// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The three tracks a message can travel on, and how each is shown.
//
// A message's label must reflect the track it *actually* used, never the one
// that was merely intended. Keeping that rule in one place is what stops the
// worst possible outcome: a bubble marked `O2` that was actually sent as
// standard OMEMO, or worse, as plaintext.
//
// See docs/src/content/docs/development/encryption.mdx.

import 'package:moxxmpp/moxxmpp.dart'
    show ExplicitEncryptionType, emeOmemo, emePomemo0;

import 'package:resonchat/domain/messaging/security.dart';

/// Which track a message used.
///
/// [stored] is shared by messages, chat overrides and the global default.
enum Track {
  /// Plaintext. Anyone with access to the server's storage can read it.
  none(EncryptionScheme.plaintext),
  standard(EncryptionScheme.omemo),
  pq(EncryptionScheme.pqOmemo);

  const Track(this.scheme);
  final EncryptionScheme scheme;
  String get label => scheme.label;

  /// The EME namespace declared for this track (XEP-0380).
  String? get emeNamespace => switch (this) {
    Track.none => null,
    Track.standard => emeOmemo,
    Track.pq => emePomemo0,
  };

  /// Recovers the track from a received EME declaration.
  ///
  /// Null when the message carried no `<encryption/>` element, which means
  /// plaintext — the only honest reading, since a sender that omits EME has
  /// not claimed encryption.
  static Track? fromEme(ExplicitEncryptionType? type) => switch (type) {
    null => Track.none,
    ExplicitEncryptionType.pomemo0 => Track.pq,
    // `omemo` is the namespace Conversations and Signal actually send;
    // `omemo1`/`omemo2` are the XEP-0384 spellings.
    ExplicitEncryptionType.omemo ||
    ExplicitEncryptionType.omemo1 ||
    ExplicitEncryptionType.omemo2 => Track.standard,
    // OTR, OpenPGP and anything unknown land here. They are encrypted,
    // just not by us, and we cannot read them — which the caller signals
    // separately as a decryption failure rather than a track.
    _ => null,
  };

  /// True when [type] is an encryption namespace we do not implement.
  static bool isForeignEncryption(ExplicitEncryptionType? type) =>
      switch (type) {
        null => false,
        ExplicitEncryptionType.otr ||
        ExplicitEncryptionType.legacyOpenPGP ||
        ExplicitEncryptionType.openPGP ||
        ExplicitEncryptionType.unknown => true,
        _ => false,
      };

  /// The token written to `chats.track_override` and to the global default.
  ///
  /// Exactly [label], so a stored value is what the user would have read off
  /// the screen. A hand-edited or restored database stays debuggable, and the
  /// two cannot drift apart because there is only one string.
  String get stored => label;

  /// Recovers a track from a stored token.
  ///
  /// Null for anything unrecognised, and the caller decides what to do. The
  /// safe default is the standard track rather than plaintext: silently
  /// downgrading a stored choice to "no encryption" would send messages in
  /// the clear because of a typo.
  static Track? fromStored(String value) {
    for (final track in values) {
      if (track.stored == value) return track;
    }
    return null;
  }
}
