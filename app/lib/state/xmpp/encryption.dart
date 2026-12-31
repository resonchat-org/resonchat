// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/rooms.dart';

/// The picker and profile use the same checks as sending. A room has no
/// device list of its own; its recipients can change while the panel is open.
final chatTrackResolutionProvider = FutureProvider.autoDispose
    .family<TrackResolution, (String, bool, Track)>((ref, input) {
      final (key, isGroup, track) = input;
      if (track == Track.none) {
        return resolveTrack(requested: track, capabilities: null);
      }
      final r = resolveChatKey(key);
      final xmpp = r.session.xmpp;
      if (isGroup) {
        ref.watch(roomStateProvider(key));
        return xmpp.resolveGroupchatTrack(roomJid: r.jid, requested: track);
      }
      ref.watch(accountHubProvider);
      return xmpp.resolveDirectTrack(JID.fromString(r.jid), track);
    });

/// Outbound [Track] for a chat, or [Track.omemo] while resolving.
///
/// The track messages in [chatJid] go out on: the per-conversation override
/// if the user set one, otherwise the global default.
///
/// This is the *choice*, not a negotiated answer and not what the peer
/// supports. Keeping the three apart is the whole point — a value that blended
/// them would silently change what the user asked for whenever a capability
/// lookup came back different.
///
/// The default is [Track.omemo]: it is the only track a third-party client
/// can read, and a fresh install that starts on plaintext would hand every new
/// conversation to anyone with access to the server.
final chatTrackProvider = FutureProvider.family<Track, String>((
  ref,
  chatKey,
) async {
  final global = ref.watch(globalTrackProvider.future);
  final override = await ref.watch(chatTrackOverrideProvider(chatKey).future);
  return override ?? await global;
});

/// The override set for [chatJid], or null when there is none.
///
/// Separate from [chatTrackProvider] because "inherits the global default" and
/// "is set to the same value as the global default" are different states: only
/// the first one follows a later change to the default.
final chatTrackOverrideProvider =
    AsyncNotifierProvider.family<ChatTrackOverride, Track?, String>(
      ChatTrackOverride.new,
    );

class ChatTrackOverride extends AsyncNotifier<Track?> {
  ChatTrackOverride(this.chatKey);
  final String chatKey;

  @override
  Future<Track?> build() {
    final r = resolveChatKey(chatKey);
    return r.session.db.conversationsDao.trackOverride(r.jid);
  }

  /// The picker, profile or chat may close while the database is writing.
  /// Invalidate from the owner of the cached choice, which outlives all three.
  Future<void> save(Track? track) async {
    final r = resolveChatKey(chatKey);
    await r.session.db.conversationsDao.setTrackOverride(r.jid, track);
    if (ref.mounted) ref.invalidateSelf();
  }
}

/// The track used by conversations with no override of their own.
final globalTrackProvider = FutureProvider<Track>(
  (ref) => ref.watch(globalDatabaseProvider).preferencesDao.globalTrack(),
);

/// Pins [chatKey] to [track], or clears the override when null.
Future<void> setChatTrack(WidgetRef ref, String chatKey, Track? track) =>
    ref.read(chatTrackOverrideProvider(chatKey).notifier).save(track);
