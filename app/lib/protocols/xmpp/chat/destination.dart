// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

Future<Track> configuredTrack(AccountDatabase db, String id) async =>
    await db.conversationsDao.trackOverride(id) ??
    await globalDatabase.preferencesDao.globalTrack();

/// A room PM uses the occupant's full JID and the direct message type.
/// Never turn a stale private recipient into a public room send.
class XmppDestination {
  XmppDestination(
    this.id, {
    required this.group,
    required this.encryptable,
    this.nick,
  });

  final String id;
  final bool group;
  final bool encryptable;
  final String? nick;

  bool get valid => nick == null || (group && nick!.isNotEmpty);
  bool get plaintextRoom => group && !encryptable;
  bool get _requiresPlaintext => plaintextRoom || nick != null;
  bool allows(Track track) =>
      valid && (!_requiresPlaintext || track == Track.none);

  JID get to =>
      nick == null ? JID.fromString(id).toBare() : JID.fromString('$id/$nick');
  String get type => group && nick == null ? 'groupchat' : 'chat';

  Future<Track> selectedTrack(AccountDatabase db, {Track? pinned}) async {
    if (!valid) throw StateError('Invalid private message destination');
    if (pinned != null) {
      if (!allows(pinned)) throw StateError('Incompatible pinned encryption');
      return pinned;
    }
    return _requiresPlaintext ? Track.none : await configuredTrack(db, id);
  }
}
