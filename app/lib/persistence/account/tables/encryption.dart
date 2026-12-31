// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

/// Persisted peer / own-other OMEMO identities (monocles `identities`).
///
/// One row per (bare JID, fingerprint). Trust and active/inactive live here so
/// the security UI and encrypt path do not depend on a live PEP fetch. Device
/// list sync flips [active]; missing from the announced list → inactive, never
/// deleted (so the user can still see and distrust old keys).
///
/// Device secrets are sealed separately from public fingerprints.
class OmemoIdentities extends Table {
  /// Bare JID that published this identity key.
  TextColumn get bareJid => text()();

  /// Lowercase hex fingerprint without whitespace (classic IK or hybrid OMEMO2).
  TextColumn get fingerprint => text()();

  /// PEP device id last associated with this fingerprint.
  IntColumn get deviceId => integer()();

  /// True for the PQ OMEMO2 stack; false for legacy OMEMO.
  BoolColumn get omemo2 => boolean()();

  /// Gajim trust wire: `untrusted` / `undecided` / `blind` / `verified`
  TextColumn get trust => text()();

  /// Currently present on the peer's announced device list for this stack.
  BoolColumn get active => boolean()();

  /// Epoch ms when this row last transitioned inactive → active; 0 if never.
  IntColumn get lastActivation => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {bareJid, fingerprint};
}

/// monocles OMEMO2 PQ identity pin: (bare JID, classical IK hex) → `<pq-ik>`.
///
/// Never overwritten except by out-of-band hybrid fingerprint verification.
/// Handshake and bundle paths only [pinIfAbsent].
class Omemo2PqPins extends Table {
  /// Peer bare JID (lowercased).
  TextColumn get bareJid => text()();

  /// Lowercase hex of classical IK `serialize()` (33 bytes, leading `0x05`).
  TextColumn get classicalFingerprint => text()();

  /// Raw ML-DSA-87 verification key (2592 bytes).
  BlobColumn get pqIk => blob()();

  @override
  Set<Column> get primaryKey => {bareJid, classicalFingerprint};
}
