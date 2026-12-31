// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

// Build as a separate target and serve on a fresh loopback origin.
// Reload once to check a cold unlock against both encrypted storage backends.

import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'package:web/web.dart' as web;

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/connection/database_connection_web.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/persistence/media_store_web.dart';
import 'package:resonchat/platform/web_instance.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/delivery.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/envelope_store_web.dart';
import 'package:resonchat/security/lock_method.dart';

// Exercise the real outbox without connecting to a public server.
class _OfflineSession implements XmppSession {
  @override
  final xmpp = _Transport();
  @override
  final account = StoredAccount(
    id: 'probe',
    config: const XmppConfig('me@example.org', '', null),
  );
  final sender = _Sender();
  @override
  bool outboxReady = false;
  @override
  ConnectionStatus get status =>
      outboxReady ? ConnectionStatus.connected : ConnectionStatus.disconnected;
  @override
  OutgoingTransport transport(String id, XmppSendOptions options) => sender;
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

class _Sender implements MessagingService, OutgoingTransport {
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
    developer.log('Web lock probe failed', name: 'WebLock', stackTrace: stack);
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
  final prefs = await openGlobalDatabase();
  web.document.title = 'account';
  final db = fresh
      ? AccountDatabase(
          await openEncryptedStore(
            '${accountDatabasePrefix}probe',
            preferIndexedDb: true,
          ),
        )
      : await openAccountDatabase(accountId: 'probe');
  const peer = 'test@example.org';
  final session = _OfflineSession();
  final outbox = Outbox(XmppDelivery(session, db), db);
  lock.onClose = () async {
    outbox.close();
    await db.close();
    await closeGlobalDatabase();
    await mediaStore.clearViewerFiles();
  };
  if (fresh) {
    await prefs.preferencesDao.setString('probe', 'saved');
    web.document.title = 'transaction';
    await db.conversationsDao.upsertChat(peer);
    await db.conversationsDao.setTrackOverride(peer, Track.omemo);
    await outbox.submit(
      peer,
      const TextContent('queued'),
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
        await db.outboxDao.clearOutbox(peer);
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
    await prefs.preferencesDao.setString('file', path);
    web.document.title = 'credential';
    await globalDatabase.accountsDao.upsert(
      const StoredAccount(
        id: 'probe',
        config: XmppConfig(peer, 'sealed', null),
      ),
    );
    web.document.title = 'enable';
    check(await lock.change(next: pin, method: LockMethod.pin));
    web.document.title = 'close';
    lock.background();
    check(lock.locked);
    lock.resume();
    check(await lock.tryUnlock(pin));
    web.window.localStorage.setItem('lock-probe', 'ready');
    // Leave both transactions open. Reload or kill the renderer here.
    final reopened = await openGlobalDatabase();
    final account = await openAccountDatabase(accountId: 'probe');
    await reopened.transaction(() async {
      await reopened.preferencesDao.setString('probe', 'uncommitted');
      await account.transaction(() async {
        await account.outboxDao.clearOutbox(peer);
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
    await openAccountDatabase(accountId: 'probe');
    throw Exception('Second writer accepted');
  } on StateError {
    // Already open in this document.
  }

  check(await prefs.preferencesDao.getString('probe') == 'saved');
  check((await db.outboxDao.pending(peer)).single.body == 'queued');
  session.outboxReady = true;
  await outbox.drain();
  await outbox.drain();
  check(session.sender.sent == 1 && !await db.outboxDao.hasPending(peer));
  final row = await db.customSelect('SELECT data FROM probe_bytes').getSingle();
  check(row.read<Uint8List>('data').last == 3);
  final path = (await prefs.preferencesDao.getString('file'))!;
  check((await mediaStore.readBytes(path))?.last == 5);
  check(
    ((await globalDatabase.accountsDao.loadAll()).single.config as XmppConfig)
            .password ==
        'sealed',
  );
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
  check(
    (await (await openGlobalDatabase()).preferencesDao.getString('probe')) ==
        'saved',
  );
  await closeGlobalDatabase();
  web.document.title = 'PASS';
}
