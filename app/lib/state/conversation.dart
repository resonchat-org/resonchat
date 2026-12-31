// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/domain/presence/contact_presence.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/protocols/matrix/contact_presence.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/state/xmpp/encryption.dart';

final matrixMemberPresenceProvider = StreamProvider.autoDispose
    .family<ContactPresence?, ({MatrixSession session, String userId})>(
      (ref, member) => watchMatrixMemberPresence(member.session, member.userId),
    );

final contactPresenceProvider = StreamProvider.autoDispose
    .family<ContactPresence?, String>((ref, chatKey) {
      final chat = ChatRef.tryParse(chatKey);
      if (chat == null) return Stream.value(null);
      final session = ref.watch(accountSessionProvider(chat.accountId));
      final id = chat.conversationId;
      if (session is MatrixSession) return watchMatrixPresence(session, id);
      if (session is! XmppSession) return Stream.value(null);
      ref.watch(blockRevisionProvider);
      final xmpp = session.xmpp;
      if (xmpp.blockedJids.contains(id)) return Stream.value(null);
      return Stream.multi((out) {
        final sub = xmpp.presenceChanges.listen(
          (_) => out.add(xmpp.presence.of(id)),
        );
        out.onCancel = sub.cancel;
        out.add(xmpp.presence.of(id));
      });
    });

final contactTypingProvider = StreamProvider.autoDispose
    .family<TypingState, String>((ref, key) {
      final chat = ChatRef.tryParse(key);
      if (chat == null) return Stream.value(TypingState.inactive);
      final session = ref.watch(accountSessionProvider(chat.accountId));
      final id = chat.conversationId;
      return switch (session) {
        MatrixSession() => session.typing.watch(id),
        XmppSession() => session.xmpp.typing.watch(id.toLowerCase()),
        _ => Stream.value(TypingState.inactive),
      };
    });

/// Global pref: pinned status banner at the top of 1:1 chats.
final pinnedStatusEnabledProvider = FutureProvider<bool>((ref) async {
  try {
    return await globalDatabase.preferencesDao.pinnedStatusMessageEnabled();
  } catch (_) {
    return true;
  }
});

/// What the user selected for future sends. Received bubbles use the
/// per-message protection supplied by the timeline instead.
final conversationEncryptionProvider =
    Provider.family<EncryptionScheme?, (String, bool)>((ref, input) {
      final (key, canEncrypt) = input;
      final session = ref.watch(
        accountSessionProvider(ChatRef.tryParse(key)!.accountId),
      );
      if (session == null) return null;
      if (session.account.protocol == ProtocolId.matrix) {
        final encrypted =
            ref.watch(conversationProvider(key))?.canEncrypt ?? canEncrypt;
        return encrypted ? EncryptionScheme.megolm : EncryptionScheme.plaintext;
      }
      final track = canEncrypt
          ? ref.watch(chatTrackProvider(key)).value ?? Track.omemo
          : Track.none;
      return track.scheme;
    });
