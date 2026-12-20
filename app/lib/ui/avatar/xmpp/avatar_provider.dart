// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/protocols/xmpp/roster/avatar.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

typedef XmppAvatarKey = ({String accountId, String jid});

final xmppAvatarProvider = FutureProvider.autoDispose
    .family<Uint8List?, XmppAvatarKey>((ref, key) async {
      final (:accountId, :jid) = key;
      final session = ref.watch(accountSessionProvider(accountId));
      if (session is! XmppSession) return null;
      final xmpp = session.xmpp;
      final db = session.db;
      final cache = _cacheFor(session);
      final parsed = JID.fromString(jid);
      final bare = parsed.toBare();
      // Gajim GroupchatParticipant: full room/nick is the occupant address.
      // A public room hides real JIDs, so this is the path those members take.
      if (parsed.resource.isNotEmpty) {
        final sub = xmpp.vcardAvatarUpdates.listen((updated) {
          if (updated == parsed.toString()) ref.invalidateSelf();
        });
        ref.onDispose(sub.cancel);
        return _loadOccupantAvatar(session, parsed, jid);
      }

      final seeded = cache[jid];
      final manager = xmpp.avatarManager;

      // XEP-0084 (own / contact PEP) — bare JIDs only; occupants use vCard.
      if (manager != null) {
        final id = await latestAvatarId(manager, bare);
        if (id != null) {
          // Same item id as last time means the bytes are the same, and the fetch
          // is the expensive part.
          if (seeded != null && await lastAvatarHash(db, jid) == id) {
            return seeded;
          }
          final avatar = await fetchAvatar(manager, bare, id: id);
          if (avatar != null) {
            await noteAvatarChanged(db, jid, id);
            cache[jid] = avatar.bytes;
            return avatar.bytes;
          }
        }
      }

      // Local publish this session (own avatar or MUC vCard) — keep showing it
      // even when PEP metadata is empty (rooms never publish XEP-0084).
      if (seeded != null && seeded.isNotEmpty) return seeded;

      // Room vCard-temp PHOTO. Occupants return above: their IQ goes to
      // room/nick and is accepted only when it matches the presence hash.
      final vcard = xmpp.vcard;
      if (vcard == null) return null;
      final fromVcard = await fetchVCardAvatar(vcard, bare);
      if (fromVcard == null) return null;
      cache[jid] = fromVcard.bytes;
      await noteAvatarChanged(db, jid, await fromVcard.hash);
      return fromVcard.bytes;
    });

// A disconnected session releases its cache, including private room photos.
final _avatars = Expando<Map<String, Uint8List>>();
Map<String, Uint8List> _cacheFor(XmppSession session) =>
    _avatars[session] ??= {};

void seedAvatarCache(XmppSession session, String jid, Uint8List bytes) {
  _cacheFor(session)[jid] = bytes;
}

/// Re-read a locally published avatar without refreshing unrelated contacts.
void refreshAvatar(Ref ref, XmppSession session, String jid) {
  ref.invalidate(xmppAvatarProvider((accountId: session.account.id, jid: jid)));
}

/// Occupant face for [cacheKey] (`room@server/nick`).
///
/// XEP-0153, the way Gajim loads a GroupchatParticipant: presence on that
/// full JID carries `<x xmlns='vcard-temp:x:update'><photo>sha1</photo></x>`.
/// No hash, or an empty `<photo/>`, means there is nothing to fetch — a
/// query without one is answered by the room, and the room's PHOTO is what
/// then shows up on every anonymous member. A photo is kept only when its
/// SHA-1 equals the hash that presence advertised.
Future<Uint8List?> _loadOccupantAvatar(
  XmppSession owner,
  JID occupant,
  String cacheKey,
) async {
  final advertised = owner.xmpp.vcard?.photoHashFor(occupant);
  final cache = _cacheFor(owner);
  final seeded = cache[cacheKey];
  if (advertised == null || advertised.isEmpty) {
    // Drop a room photo cached under this nick by an earlier bare-JID query.
    if (seeded != null) cache.remove(cacheKey);
    return null;
  }
  if (seeded != null && seeded.isNotEmpty) {
    final seededHash = await AvatarData(
      bytes: seeded,
      mimeType: 'image/png',
    ).hash;
    if (occupantAvatarAccepted(
      advertisedSha1: advertised,
      photoSha1: seededHash,
    )) {
      return seeded;
    }
    cache.remove(cacheKey);
  }
  final vcard = owner.xmpp.vcard;
  if (vcard == null) return null;
  final avatar = await fetchVCardAvatar(vcard, occupant);
  if (avatar == null) return null;
  final got = await avatar.hash;
  // Presence can move the hash while the IQ is in flight. The bytes have to
  // match what is advertised now, not what was advertised when we asked.
  final current = owner.xmpp.vcard?.photoHashFor(occupant);
  if (!occupantAvatarAccepted(advertisedSha1: current, photoSha1: got)) {
    return null;
  }
  cache[cacheKey] = avatar.bytes;
  await noteAvatarChanged(owner.db, cacheKey, got);
  return avatar.bytes;
}
