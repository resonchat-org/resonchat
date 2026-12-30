// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

// Build as a separate target and serve on a fresh loopback origin.
// Reload once to check a cold unlock against both encrypted storage backends.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'package:web/web.dart' as web;

import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/database_connection_web.dart';
import 'package:resonchat/persistence/media_store_web.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/platform/web_instance.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/envelope_store_web.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/security/vault.dart';

// Exercise the real outbox without connecting to a public server.
class _OfflineSession implements XmppSession {
  @override
  final xmpp = _Transport();
  final sender = _Sender();
  @override
  bool outboxReady = false;
  @override
  ConnectionStatus get status =>
      outboxReady ? ConnectionStatus.connected : ConnectionStatus.disconnected;
  @override
  MessagingService messaging(String id, {SendOptions? options}) => sender;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Transport implements XmppService {
  @override
  Set<String> blockedJids = {};

  @override
  String allocateStanzaId() => 'probe-id';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sender implements MessagingService {
  int sent = 0;
  @override
  Future<ChatSendResult> sendText(
    String text, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    String? submittedDraft,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    check(text == 'queued');
    sent++;
    return const ChatSendResult(sent: true, queued: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void check(bool ok) {
  if (!ok) throw StateError(web.document.title);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await probe();
  } catch (e, stack) {
    web.document.title = 'FAIL ${web.document.title} ${e.runtimeType}';
    debugPrintStack(stackTrace: stack);
  }
}

Future<void> probe() async {
  web.document.title = 'instance';
  check(['localhost', '127.0.0.1'].contains(Uri.base.host));
  if (!await acquireInstance()) {
    web.document.title = 'BUSY';
    return;
  }
  const pin = 'AD39';
  const password = 'test-only local phrase';
  const credentials = ProtectedStorage(platformKeyStore);
  final keys = BrowserKeys();
  final fresh = await keys.read() == null;
  if (!fresh) check(web.window.localStorage.getItem('lock-probe') == 'ready');
  installVault();
  final lock = AppLock.instance;
  web.document.title = 'vault';
  await lock.prepare();
  if (fresh) {
    check(!lock.locked);
  } else {
    check(lock.locked);
    check(!await lock.tryUnlock('FFFF'));
    check(await lock.tryUnlock(pin));
  }

  web.document.title = 'preferences';
  final prefs = await openAppPrefs();
  web.document.title = 'account';
  final db = fresh
      ? AppDatabase(
          await openEncryptedStore(
            '${accountDatabasePrefix}probe',
            preferIndexedDb: true,
          ),
        )
      : await openAppDatabase(accountId: 'probe');
  const peer = 'test@example.org';
  final session = _OfflineSession();
  final outbox = Outbox(session, db);
  lock.onClose = () async {
    outbox.close();
    await db.close();
    await closeAppPrefs();
    await mediaStore.clearViewerFiles();
  };
  if (fresh) {
    await prefs.setString('probe', 'saved');
    web.document.title = 'transaction';
    await db.upsertChat(peer);
    await db.setTrackOverride(peer, Track.omemo);
    await outbox.enqueue(
      peer,
      'queued',
      lookupAppLocalizations(const Locale('en')),
    );
    check(session.sender.sent == 0);
    await db.transaction(() async {
      await db.customStatement('CREATE TABLE probe_bytes (data BLOB)');
      await db.customStatement('INSERT INTO probe_bytes VALUES (?)', [
        Uint8List.fromList([1, 2, 3]),
      ]);
    });
    try {
      await db.transaction(() async {
        await db.setMetaValue(Outbox.key(peer), 'rollback');
        throw const FormatException();
      });
    } on FormatException {
      /* expected */
    }
    web.document.title = 'media';
    final path = await mediaStore.writeBytes(
      Uint8List.fromList([4, 5]),
      'probe',
    );
    await prefs.setString('file', path);
    web.document.title = 'credential';
    await credentials.write(key: 'probe', value: 'sealed');
    web.document.title = 'enable';
    check(await lock.change(next: pin, method: LockMethod.pin));
    web.document.title = 'close';
    lock.background();
    check(lock.locked);
    lock.resume();
    check(await lock.tryUnlock(pin));
    web.window.localStorage.setItem('lock-probe', 'ready');
    // Leave both transactions open. Reload or kill the renderer here.
    final reopened = await openAppPrefs();
    final account = await openAppDatabase(accountId: 'probe');
    await reopened.transaction(() async {
      await reopened.setString('probe', 'uncommitted');
      await account.transaction(() async {
        await account.deleteMetaValue(Outbox.key(peer));
        web.document.title = 'RELOAD';
        await Completer<void>().future;
      });
    });
    return;
  }
  web.document.title = 'restore';
  for (final store in [db, prefs]) {
    check(
      (await store.customSelect('PRAGMA integrity_check').getSingle())
              .data
              .values
              .single ==
          'ok',
    );
  }
  try {
    await openAppDatabase(accountId: 'probe');
    throw Exception('Second writer accepted');
  } on StateError {
    // Already open in this document.
  }

  check(await prefs.getString('probe') == 'saved');
  check(
    Outbox.decode(await db.metaValue(Outbox.key(peer))).single['text'] ==
        'queued',
  );
  session.outboxReady = true;
  await outbox.drain();
  await outbox.drain();
  check(
    session.sender.sent == 1 && await db.metaValue(Outbox.key(peer)) == null,
  );
  final row = await db.customSelect('SELECT data FROM probe_bytes').getSingle();
  check(row.read<Uint8List>('data').last == 3);
  final path = (await prefs.getString('file'))!;
  check((await mediaStore.readBytes(path))?.last == 5);
  check(await credentials.read(key: 'probe') == 'sealed');
  web.document.title = 'switch';
  check(
    await lock.change(
      current: pin,
      next: password,
      method: LockMethod.password,
    ),
  );
  lock.lockNow();
  check(!await lock.tryUnlock('wrong password'));
  check(await lock.tryUnlock(password));
  web.document.title = 'disable';
  check(await lock.change(current: password));
  check((await (await openAppPrefs()).getString('probe')) == 'saved');
  await closeAppPrefs();
  web.document.title = 'PASS';
}
