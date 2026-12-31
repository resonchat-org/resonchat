// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show AnnotationsManager, JID;

import 'package:resonchat/persistence/account/cache_dao.dart';

class NoteConflict implements Exception {}

/// Include the current connection manager in the provider key so a reconnect
/// reloads the server copy. A missing manager leaves the cached note readable.
typedef ContactNote = ({
  AnnotationsManager? manager,
  CacheDao? cache,
  String peer,
});

extension ContactNoteAccess on ContactNote {
  bool get online => manager != null;
  bool get useCache => cache != null && manager?.notes == null;
  Future<String?> cached() => cache!.cachedContactNote(peer);
  Future<String> load() => manager!.load(JID.fromString(peer));

  Future<void> save(String original, String raw) {
    final next = raw.trim().isEmpty ? '' : raw;
    return manager!.update(JID.fromString(peer), (current) {
      if (current != original && current != next) throw NoteConflict();
      return next;
    });
  }
}
