// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';

/// Conversations-style sheet: all / highlighted / never for groups.
Future<void> pickChatNotifyMode(
  BuildContext context, {
  required AccountDatabase db,
  required Chat chat,
  required String chatKey,
}) async {
  final settings = await pickNotifySettings(
    context,
    chatNotifyModeOf(muted: chat.muted, alwaysNotify: chat.alwaysNotify),
    except: decodeNotifyExcept(chat.notifyExcept).toSet(),
    loadPeople: chat.isGroup ? () => _members(chat, chatKey) : null,
  );
  if (settings != null) {
    await db.conversationsDao.setChatNotifySettings(
      chat.jid,
      mode: settings.mode,
      except: settings.except.toList(),
    );
  }
}

Future<List<NotifyPerson>> _members(Chat chat, String chatKey) async {
  final resolved = resolveChatKey(chatKey);
  final members = await resolved.session.xmpp.membership.displayMembers(
    resolved.jid,
  );
  final mineNick = chat.mucNick.trim();
  final mineJid = resolved.session.account.userId.trim().toLowerCase();
  final people = <NotifyPerson>[];
  final seen = <String>{};
  for (final occupant in members) {
    final nick = occupant.nick.trim();
    if (nick.isEmpty) continue;
    if (mineNick.isNotEmpty && nick == mineNick) continue;
    final jid = occupant.realJid?.trim();
    if (jid != null && jid.toLowerCase() == mineJid) continue;
    final key = notifyExceptKey(realJid: jid, nick: nick);
    if (!seen.add(key)) continue;
    people.add((key: key, nick: nick, address: jid));
  }
  return people;
}
