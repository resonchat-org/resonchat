// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Persist XEP-0198 Stream Management state in the account Drift meta table.

import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/persistence/account/account_database.dart';

const smStateMetaKey = 'sm_state';

/// [StreamManagementManager] that commits counters / resumption id to [db].
class DriftStreamManagementManager extends StreamManagementManager {
  DriftStreamManagementManager(
    this._db, {
    this.requestedResource,
    super.ackTimeout,
  });

  final AccountDatabase _db;
  // The server may assign a different resource. Resume only if our own
  // requested name (including its disclosure policy) has not changed.
  final String? requestedResource;
  static final _log = Logger('DriftStreamManagementManager');

  static Future<void> clearStoredState(AccountDatabase db) async {
    try {
      await db.metadataDao.deleteMetaValue(smStateMetaKey);
    } catch (e, st) {
      _log.warning('failed to clear SM state: $e', e, st);
    }
  }

  @override
  bool shouldTriggerAckedEvent(Stanza stanza) =>
      stanza.tag == 'message' && stanza.id != null;

  @override
  Future<void> commitState() async {
    final s = state;
    if (s.streamResumptionId == null || (s.resource ?? '').isEmpty) {
      if (s.c2s == 0 && s.s2c == 0) {
        await clearStoredState(_db);
      }
      return;
    }
    final payload = jsonEncode({
      'resource': s.resource,
      'requestedResource': requestedResource,
      'c2s': s.c2s,
      's2c': s.s2c,
      'streamResumptionId': s.streamResumptionId,
      'streamResumptionLocation': s.streamResumptionLocation,
    });
    try {
      await _db.metadataDao.setMetaValue(smStateMetaKey, payload);
    } catch (e, st) {
      _log.warning('failed to commit SM state: $e', e, st);
    }
  }

  @override
  Future<void> loadState() async {
    try {
      final raw = await _db.metadataDao.metaValue(smStateMetaKey);
      if (raw == null || raw.isEmpty) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (map['requestedResource'] != requestedResource) return;
      final c2s = map['c2s'];
      final s2c = map['s2c'];
      final id = map['streamResumptionId'];
      final resource = map['resource'];
      if (c2s is! int ||
          c2s < 0 ||
          c2s >= xmlUintMax ||
          s2c is! int ||
          s2c < 0 ||
          s2c >= xmlUintMax ||
          id is! String ||
          id.isEmpty ||
          resource is! String ||
          resource.isEmpty) {
        return;
      }
      await setState(
        StreamManagementState(
          c2s,
          s2c,
          resource: resource,
          streamResumptionId: id,
          streamResumptionLocation: map['streamResumptionLocation'] as String?,
        ),
      );
    } catch (e, st) {
      _log.warning('failed to load SM state: $e', e, st);
    }
  }
}
