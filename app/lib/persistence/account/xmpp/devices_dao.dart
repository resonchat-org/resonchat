// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';

class DevicesDao extends DatabaseAccessor<AccountDatabase> {
  DevicesDao(super.db);

  /// Classic OMEMO device ids this installation has published.
  Future<Set<int>> publishedOmemoDeviceIds() =>
      _publishedDeviceIds('omemo_published_ids');

  Future<void> savePublishedOmemoDeviceIds(Set<int> ids) => attachedDatabase
      .metadataDao
      .setMetaValue('omemo_published_ids', ids.join(','));

  /// OMEMO2 / PQ device ids this installation has published.
  Future<Set<int>> publishedPqDeviceIds() =>
      _publishedDeviceIds('omemo2_published_ids');

  Future<void> savePublishedPqDeviceIds(Set<int> ids) => attachedDatabase
      .metadataDao
      .setMetaValue('omemo2_published_ids', ids.join(','));

  Future<Set<int>> _publishedDeviceIds(String metaKey) async {
    final raw = await attachedDatabase.metadataDao.metaValue(metaKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      return raw
          .split(',')
          .map((s) => int.tryParse(s.trim()))
          .whereType<int>()
          .toSet();
    } catch (_) {
      return const {};
    }
  }

  Stream<List<({String jid, String fingerprint, Uint8List key})>>
  pinPages() async* {
    var cursor = 0;
    while (true) {
      final pins = await customSelect(
        'SELECT rowid AS n,* FROM omemo2_pq_pins WHERE rowid>? ORDER BY rowid LIMIT 128',
        variables: [Variable(cursor)],
      ).get();
      if (pins.isEmpty) break;
      cursor = pins.last.read<int>('n');
      yield [
        for (final row in pins)
          (
            jid: row.read<String>('bare_jid'),
            fingerprint: row.read<String>('classical_fingerprint'),
            key: row.read<Uint8List>('pq_ik'),
          ),
      ];
    }
  }

  Future<void> importPin(String jid, String fingerprint, Uint8List key) =>
      customStatement(
        'INSERT OR IGNORE INTO omemo2_pq_pins (bare_jid,classical_fingerprint,pq_ik) VALUES (?,?,?)',
        [jid, fingerprint, key],
      );
  static String _normJid(String jid) => jid.toLowerCase();

  static String _normFp(String fingerprint) =>
      fingerprint.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  Future<Uint8List?> pinnedPqIdentity(String name, String ikFingerprint) async {
    final bare = _normJid(name);
    final fp = _normFp(ikFingerprint);
    final row =
        await (select(attachedDatabase.omemo2PqPins)..where(
              (t) => t.bareJid.equals(bare) & t.classicalFingerprint.equals(fp),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    return Uint8List.fromList(row.pqIk);
  }

  Future<Uint8List> pinIfAbsent(
    String name,
    String ikFingerprint,
    Uint8List key,
  ) async {
    final bare = _normJid(name);
    final fp = _normFp(ikFingerprint);
    // INSERT OR IGNORE — a concurrent pin is never overwritten.
    await into(attachedDatabase.omemo2PqPins).insert(
      Omemo2PqPinsCompanion.insert(
        bareJid: bare,
        classicalFingerprint: fp,
        pqIk: key,
      ),
      mode: InsertMode.insertOrIgnore,
    );
    final pinned = await pinnedPqIdentity(bare, fp);
    return pinned ?? Uint8List.fromList(key);
  }

  /// Replace a pin — only for out-of-band hybrid fingerprint verification.
  Future<void> replacePin(
    String name,
    String ikFingerprint,
    Uint8List key,
  ) async {
    await into(attachedDatabase.omemo2PqPins).insertOnConflictUpdate(
      Omemo2PqPinsCompanion.insert(
        bareJid: _normJid(name),
        classicalFingerprint: _normFp(ikFingerprint),
        pqIk: key,
      ),
    );
  }

  Future<void> unpin(String name, String ikFingerprint) async {
    final bare = _normJid(name);
    final fp = _normFp(ikFingerprint);
    await (delete(attachedDatabase.omemo2PqPins)..where(
          (t) => t.bareJid.equals(bare) & t.classicalFingerprint.equals(fp),
        ))
        .go();
  }
}
