// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/protocols/xmpp/roster/avatar.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/state/xmpp/rooms.dart';
import 'package:resonchat/ui_features/avatar/room_avatar_members.dart';

typedef XmppAvatarKey = ({String accountId, String jid});

String occupantAvatarJid(String room, String nick, String? realJid) {
  final real = realJid?.trim() ?? '';
  return real.isEmpty ? '$room/$nick' : real;
}

final xmppRoomAvatarMembersProvider = Provider.autoDispose
    .family<List<({String jid, String nick})>, ChatRef>((ref, chat) {
      final session = ref.watch(accountSessionProvider(chat.accountId));
      if (session is! XmppSession) return const [];
      ref.watch(blockRevisionProvider);
      final room = chat.conversationId;
      final xmpp = session.xmpp;
      final occupants =
          ref.watch(roomStateProvider(chat.key)).value?.occupants ??
          xmpp.membership.savedMembers(room);
      final members = occupants
          .where((o) => o.affiliation != 'outcast' && o.nick.trim().isNotEmpty)
          .map(
            (o) =>
                (jid: occupantAvatarJid(room, o.nick, o.realJid), nick: o.nick),
          )
          .where((member) => !xmpp.blockedJids.contains(member.jid));
      return roomAvatarMembers(room, members, (member) => member.jid);
    });

final xmppAvatarProvider = StreamProvider.autoDispose
    .family<Uint8List?, XmppAvatarKey>((ref, key) {
      final session = ref.watch(accountSessionProvider(key.accountId));
      if (session is! XmppSession) return Stream.value(null);
      final xmpp = session.xmpp;
      final jid = JID.fromString(key.jid);
      var disposed = false;
      ref.onDispose(() => disposed = true);
      final connection = xmpp.stateChanges.listen((state) {
        if (!disposed &&
            (state == ConnectionStatus.connected || jid.resource.isNotEmpty)) {
          ref.invalidateSelf();
        }
      });
      ref.onDispose(connection.cancel);
      final updates = xmpp.vcardAvatarUpdates.listen((updated) {
        if (!disposed && updated == jid.toString()) ref.invalidateSelf();
      });
      ref.onDispose(updates.cancel);
      return _avatars(session, jid, () => disposed);
    });

Stream<Uint8List?> _avatars(
  XmppSession session,
  JID jid,
  bool Function() disposed,
) async* {
  final db = session.db;
  final xmpp = session.xmpp;
  final key = jid.toString();
  final cached = await db.cacheDao.cachedAvatar(key);
  if (disposed()) return;
  final connected = xmpp.state == ConnectionStatus.connected;
  if (jid.resource.isNotEmpty) {
    // A room/nick can be reassigned. Only reuse bytes whose hash matches
    // current XEP-0153 presence, including after a slow vCard request.
    final vcard = xmpp.vcard;
    final advertised = vcard?.photoHashFor(jid);
    if (!connected ||
        vcard == null ||
        advertised == null ||
        advertised.isEmpty) {
      yield null;
      return;
    }
    if (cached != null &&
        occupantAvatarAccepted(
          advertisedSha1: advertised,
          photoSha1: cached.revision,
        )) {
      yield cached.bytes;
      return;
    }
    yield null;
    final avatar = await fetchVCardAvatar(vcard, jid);
    if (avatar == null || disposed()) return;
    final hash = await avatar.hash;
    if (disposed() ||
        !occupantAvatarAccepted(
          advertisedSha1: vcard.photoHashFor(jid),
          photoSha1: hash,
        )) {
      return;
    }
    final bytes = await cacheAvatar(db, key, hash, avatar.bytes);
    if (bytes != null && !disposed()) yield bytes;
    return;
  }

  yield cached?.bytes;
  if (!connected || disposed()) return;
  final manager = xmpp.avatarManager;
  final id = manager == null ? null : await latestAvatarId(manager, jid);
  if (disposed()) return;
  if (manager != null && id != null && id.isNotEmpty) {
    if (cached?.revision == 'pep:$id') return;
    final avatar = await fetchAvatar(manager, jid, id: id);
    if (disposed()) return;
    if (avatar != null) {
      final bytes = await cacheAvatar(db, key, 'pep:$id', avatar.bytes);
      if (bytes != null && !disposed()) yield bytes;
      return;
    }
  }
  // A failed PEP lookup does not revoke a previously published avatar.
  if (cached?.revision.startsWith('pep:') == true && id != '') return;
  final vcard = xmpp.vcard;
  if (vcard == null) return;
  var empty = false;
  final photo = await fetchVCardAvatar(vcard, jid, onEmpty: () => empty = true);
  if (disposed()) return;
  if (photo != null) {
    final hash = await photo.hash;
    if (disposed() || cached?.revision == hash) return;
    final bytes = await cacheAvatar(db, key, hash, photo.bytes);
    if (bytes != null && !disposed()) yield bytes;
  } else if (empty && cached != null) {
    await db.cacheDao.forgetAvatar(key);
    yield null;
  }
}

/// Cache the exact image that was published, even if the sheet was closed.
Future<bool> publishXmppAvatar(
  XmppSession session,
  Uint8List bytes, {
  String? roomJid,
}) async {
  final photo = await prepareAvatarImage(bytes);
  if (photo == null) return false;
  try {
    final ok = roomJid == null
        ? await session.xmpp.publishAccountAvatar(photo)
        : await session.xmpp.publishMucAvatar(roomJid, photo);
    if (!ok) return false;
  } catch (_) {
    return false;
  }
  final hash = await photo.hash;
  await cacheAvatar(
    session.db,
    roomJid ?? session.account.userId,
    roomJid == null ? 'pep:$hash' : hash,
    photo.bytes,
  );
  return true;
}

/// Re-read a locally published avatar without refreshing unrelated contacts.
void refreshAvatar(Ref ref, XmppSession session, String jid) {
  ref.invalidate(xmppAvatarProvider((accountId: session.account.id, jid: jid)));
}
