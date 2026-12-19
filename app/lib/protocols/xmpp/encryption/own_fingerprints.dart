// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Own-device fingerprint pair for UI (monocles hybrid + legacy).

import 'package:omemo_dart/omemo_dart.dart';

/// Hybrid (OMEMO2 display) and legacy (classical serialize hex) fingerprints.
class OwnFingerprints {
  const OwnFingerprints({required this.hybrid, required this.legacy});

  /// SHA3-512 hybrid hex (128 chars), empty before the B track is up.
  /// Display with [formatFingerprint].
  final String hybrid;

  /// Classical IdentityKey.serialize() hex (66 chars, leading `05`).
  /// Display with [formatFingerprint] (strips `05`).
  final String legacy;
}

/// Resolve both fingerprints.
///
/// [legacyDevice] is the A-track / Conversations identity. [hybrid] comes from
/// the OMEMO2 device; it never falls back to the A-track key, the stacks stay
/// separate (monocles).
Future<OwnFingerprints> loadOwnFingerprints({
  required AxolotlDevice legacyDevice,
  String? hybrid,
}) async => OwnFingerprints(
  hybrid: hybrid ?? '',
  legacy: await legacyDevice.fingerprint,
);
