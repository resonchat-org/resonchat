// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Dual-track negotiation state machine. Pure function so the
// core invariant is unit-testable: never emit a message a recipient device
// cannot decrypt.

/// Per-chat encryption mode.
enum EncMode {
  /// Cannot encrypt to all devices (or no devices known).
  none,

  /// Standard OMEMO interop track (Conversations / legacy).
  omemo,

  /// monocles PQ-OMEMO2 track.
  pqOmemo,
}

/// Picks the outbound track for one chat.
///
/// - `allDevices`: every recipient device id, **including our own other
///   devices** (Carbons fan-out).
/// - `pqCapable`: devices with a retrievable PQ OMEMO bundle.
/// - `omemoCapable`: devices supporting standard OMEMO.
///
/// A device counts as reachable when it is on *either* track. Auto mode
/// still prefers PQ OMEMO only when every device is PQ-capable (including our
/// own), otherwise OMEMO so mixed chats stay readable. A device on neither
/// track yields [EncMode.none].
EncMode decideEncMode({
  required Set<int> allDevices,
  required Set<int> pqCapable,
  required Set<int> omemoCapable,
}) {
  if (allDevices.isEmpty) return EncMode.none;

  // Invariant 1: unreachable by both tracks blocks sending.
  // PQ-only devices (no usable classic bundle) are still reachable via PQ OMEMO.
  if (!allDevices.every(
    (d) => omemoCapable.contains(d) || pqCapable.contains(d),
  )) {
    return EncMode.none;
  }

  if (allDevices.every(pqCapable.contains)) return EncMode.pqOmemo;
  return EncMode.omemo;
}
