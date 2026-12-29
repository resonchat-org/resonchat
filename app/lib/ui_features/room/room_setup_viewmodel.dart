// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

typedef Invitee = ({String jid, String label});
typedef RoomCreation = ({
  ChatRef? chat,
  Object? error,
  InviteFailure? inviteFailure,
});

final roomSetupProvider = Provider(
  (ref) => RoomSetupViewModel(ref.watch(accountHubProvider)),
);

class RoomSetupViewModel {
  RoomSetupViewModel(this.hub);
  final AccountHub hub;

  Future<List<Invitee>> invitees(String id) async {
    final session = hub.session(id);
    if (session == null) return const [];
    final users = switch (session) {
      XmppSession s => await s.rooms.invitees(),
      MatrixSession s => await s.rooms.invitees(),
      _ => <String, String>{},
    };
    users.remove(session.account.userId);
    return [
      for (final user in users.entries) (jid: user.key, label: user.value),
    ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  }

  String? aliasServer(String? id) {
    final session = id == null ? null : hub.session(id);
    return session is MatrixSession ? session.rooms.aliasServer : null;
  }

  Future<String?> suggestAddress(String id) async => switch (hub.session(id)) {
    MatrixSession s => s.rooms.suggestAddress(),
    XmppSession s => await s.rooms.suggestAddress(),
    _ => null,
  };

  Future<RoomCreation> create(
    String? id,
    String name, {
    List<String> invitees = const [],
    String? channelAddress,
  }) async {
    final session = id == null ? null : hub.session(id);
    if (session is MatrixSession) {
      final chat = channelAddress == null
          ? await session.rooms.createGroup(name, invitees)
          : await session.rooms.createChannel(name, channelAddress);
      return (chat: chat, error: null, inviteFailure: null);
    }
    if (session is! XmppSession) {
      return (chat: null, error: 'no_account', inviteFailure: null);
    }
    final result = channelAddress == null
        ? await session.rooms.createGroup(name, invitees)
        : await session.rooms.createChannel(name, channelAddress);
    return (
      chat: result.ok ? session.rooms.refFor(result.roomJid!) : null,
      error: result.error,
      inviteFailure: result.inviteFailure,
    );
  }

  Future<({String? key, Object? error})> join(
    String accountId,
    String address,
    String nick, {
    String? title,
  }) async {
    final session = hub.session(accountId);
    try {
      if (session is MatrixSession) {
        final result = await session.contacts.startChat(address);
        return (key: result.chatKey, error: null);
      }
      if (session is! XmppSession) return (key: null, error: null);
      final failure = await session.rooms.join(
        address,
        nick: nick,
        title: title,
      );
      return (
        key: failure == null ? session.rooms.refFor(address).key : null,
        error: failure,
      );
    } catch (error) {
      return (key: null, error: error);
    }
  }
}

String describeCreateError(AppLocalizations l10n, Object? code) {
  return switch (code) {
    'no_account' => l10n.noAccountReady,
    'no_muc_service' => l10n.noMucService,
    'invalid_jid' => l10n.invalidRoomAddress,
    'no_nick' => l10n.nicknameRequired,
    'room_configuration_failed' => l10n.roomSettingsSaveFailed,
    _ => describeRoomError(l10n, code, l10n.createRoomFailed),
  };
}
