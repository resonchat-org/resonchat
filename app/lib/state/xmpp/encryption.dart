// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/providers.dart';

/// Live capability snapshot for a chat, or null while resolving.
///
/// The encryption info page shows this so the user can see exactly which
/// devices are counted as recipients.
final chatCapabilitiesProvider =
    FutureProvider.family<ChatCapabilities?, String>((ref, chatKey) async {
      ref.watch(accountHubProvider);
      final r = resolveChatKey(chatKey);
      final xmpp = r.session.xmpp;
      // B-track capability must not wait on the classic OMEMO manager.
      if (xmpp.omemo == null && !(xmpp.bTrackReady)) return null;
      final caps = await xmpp.capabilitiesFor(JID.fromString(r.jid));
      if (caps == null || !caps.reliable) return null;
      return caps;
    });

/// Outbound [Track] for a chat, or [Track.standard] while resolving.
///
/// The track messages in [chatJid] go out on: the per-conversation override
/// if the user set one, otherwise the global default.
///
/// This is the *choice*, not a negotiated answer and not what the peer
/// supports. Keeping the three apart is the whole point — a value that blended
/// them would silently change what the user asked for whenever a capability
/// lookup came back different.
///
/// The default is [Track.standard]: it is the only track a third-party client
/// can read, and a fresh install that starts on plaintext would hand every new
/// conversation to anyone with access to the server.
final chatTrackProvider = FutureProvider.family<Track, String>((
  ref,
  chatKey,
) async {
  final global = ref.watch(globalTrackProvider.future);
  final r = resolveChatKey(chatKey);
  final override = await r.session.db.trackOverride(r.jid);
  return override ?? await global;
});

/// The override set for [chatJid], or null when there is none.
///
/// Separate from [chatTrackProvider] because "inherits the global default" and
/// "is set to the same value as the global default" are different states: only
/// the first one follows a later change to the default.
final chatTrackOverrideProvider = FutureProvider.family<Track?, String>((
  ref,
  chatKey,
) {
  final r = resolveChatKey(chatKey);
  return r.session.db.trackOverride(r.jid);
});

/// The track used by conversations with no override of their own.
final globalTrackProvider = FutureProvider<Track>(
  (ref) => ref.watch(prefsDatabaseProvider).globalTrack(),
);

/// Pins [chatKey] to [track], or clears the override when null.
Future<void> setChatTrack(WidgetRef ref, String chatKey, Track? track) async {
  final r = resolveChatKey(chatKey);
  await r.session.db.setTrackOverride(r.jid, track);
  ref.invalidate(chatTrackOverrideProvider(chatKey));
  ref.invalidate(chatTrackProvider(chatKey));
}
