// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/encryption.dart';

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
          ? ref.watch(chatTrackProvider(key)).value ?? Track.standard
          : Track.none;
      return track.scheme;
    });
