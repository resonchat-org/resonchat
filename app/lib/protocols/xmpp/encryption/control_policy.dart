// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

/// How an outbound XMPP control event may travel.
enum ControlEventTransport {
  /// Existing plaintext path. All privacy switches still apply.
  plaintext,

  /// OMEMO2 (PQ) SCE envelope using the trusted PQ manager.
  pqOmemo,

  /// No safe transport: send nothing rather than downgrade.
  blocked,
}

/// The effective protection policy of one conversation.
class ControlEventPolicy {
  const ControlEventPolicy(this.chat, this.track);

  final Chat chat;

  /// Effective track, or null when an explicit override cannot be parsed or
  /// the global default could not be read.
  final Track? track;
}

/// Resolves the same effective track used by the outbound message path.
///
/// A room that cannot encrypt is plaintext regardless of the global default.
/// Unreadable policy is returned as a null track, never guessed into
/// plaintext; callers decide whether their control event can safely fall
/// back to the existing plaintext path.
Future<ControlEventPolicy?> resolveControlEventPolicy({
  required AccountDatabase? db,
  required String chatJid,
  required Future<Track> Function() globalTrack,
}) async {
  if (db == null) return null;
  final Chat? chat;
  try {
    chat = await db.conversationsDao.getChat(chatJid);
  } catch (_) {
    return null;
  }
  if (chat == null) return null;
  Track? track;
  if (chat.trackOverride.isEmpty) {
    try {
      track = await globalTrack();
    } catch (_) {
      track = null;
    }
  } else {
    track = Track.fromStored(chat.trackOverride);
  }
  final effective = chat.isGroup && !chat.mucPrivateNonAnonymous
      ? Track.none
      : track;
  return ControlEventPolicy(chat, effective);
}

/// Transport for a displayed marker.
///
/// Direct chats keep their existing plaintext path unless PQ is selected.
/// A protected group (OMEMO or an unreadable policy) keeps task-5's
/// suppression: only PQ may encrypt the marker. A group explicitly set to
/// plaintext may still mark a known-plaintext message in the clear.
ControlEventTransport displayedMarkerTransport({
  required ControlEventPolicy? policy,
  required bool group,
  required String targetEncMode,
}) {
  final track = policy?.track;
  if (!group) {
    return track == Track.pqOmemo
        ? ControlEventTransport.pqOmemo
        : ControlEventTransport.plaintext;
  }
  if (track == Track.pqOmemo) return ControlEventTransport.pqOmemo;
  if (track == Track.none && targetEncMode == Track.none.stored) {
    return ControlEventTransport.plaintext;
  }
  return ControlEventTransport.blocked;
}

/// Transport for controls whose baseline has no legacy encrypted form.
///
/// PQ selects SCE; every other known policy keeps the existing plaintext
/// path. An unreadable policy stays on that existing path unless a caller
/// has stronger evidence (for example a protected target message).
ControlEventTransport plaintextOrPqTransport(ControlEventPolicy? policy) =>
    policy?.track == Track.pqOmemo
    ? ControlEventTransport.pqOmemo
    : ControlEventTransport.plaintext;

/// Transport for a group reaction.
///
/// Group reactions do not yet identify their target and sender through the PQ
/// envelope, so a protected or unreadable group policy must not fall back to
/// plaintext. Only a group explicitly on the plaintext track may react in the
/// clear, and only to a message whose own record is known plaintext.
ControlEventTransport groupReactionTransport(
  ControlEventPolicy? policy, {
  required String targetEncMode,
}) {
  if (policy == null) return ControlEventTransport.blocked;
  return policy.track == Track.none && targetEncMode == Track.none.stored
      ? ControlEventTransport.plaintext
      : ControlEventTransport.blocked;
}

/// How a retraction of our own message may be sent.
///
/// Legacy OMEMO can protect a retraction by encrypting its fallback body while
/// keeping the XEP-0424 metadata outside; PQ puts the whole retraction inside
/// the SCE envelope.
enum RetractionTransport { plaintext, omemo, pqOmemo, blocked }

/// Chooses the retraction transport from the current conversation policy and
/// the original row's recorded protection.
///
/// Plaintext is only allowed when the current track is plaintext *and* the
/// original row is known plaintext; a protected original must not be
/// retracted in the clear. Private-message retractions keep their existing
/// plaintext path because this app does not encrypt MUC private messages.
RetractionTransport retractionTransportFor({
  required ControlEventPolicy? policy,
  required String originalEncMode,
  required bool privateMessage,
}) {
  if (privateMessage) return RetractionTransport.plaintext;
  final track = policy?.track;
  return switch (track) {
    Track.pqOmemo => RetractionTransport.pqOmemo,
    Track.omemo => RetractionTransport.omemo,
    Track.none =>
      originalEncMode == Track.none.stored
          ? RetractionTransport.plaintext
          : RetractionTransport.blocked,
    null => RetractionTransport.blocked,
  };
}
