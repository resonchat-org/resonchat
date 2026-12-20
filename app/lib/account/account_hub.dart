// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:logging/logging.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/protocols/protocol.dart';

class _ActiveAccount {
  _ActiveAccount(this.session, this.db);
  late final outbox = Outbox(session, db);
  final AccountSession session;
  final AppDatabase db;
  final subscriptions = <StreamSubscription<void>>[];
  final inbox = <bool, List<Conversation>>{};
  final ready = <bool, Completer<void>>{
    for (final archived in [false, true]) archived: Completer<void>(),
  };
  void receive(bool archived, List<Conversation> rows) {
    inbox[archived] = rows;
    if (!ready[archived]!.isCompleted) ready[archived]!.complete();
  }

  Future<void> close() async {
    outbox.close();
    try {
      for (final init in ready.values) {
        if (!init.isCompleted) init.complete();
      }
      for (final sub in subscriptions) {
        await sub.cancel();
      }
      await session.dispose();
    } finally {
      await db.close();
    }
  }
}

class AccountHub extends ChangeNotifier {
  AccountHub({
    required List<Protocol> protocols,
    AccountStore? store,
    Future<AppDatabase> Function(String)? openDatabase,
  }) : _protocols = {for (final p in protocols) p.id: p},
       _store = store ?? AccountStore(),
       _openDatabase =
           openDatabase ?? ((id) => openAppDatabase(accountId: id)) {
    if (_protocols.length != protocols.length) {
      throw ArgumentError('Duplicate protocol');
    }
  }

  final Future<AppDatabase> Function(String) _openDatabase;
  final Map<ProtocolId, Protocol> _protocols;
  final _active = <String, _ActiveAccount>{};
  final _storeLock = Lock();
  final AccountStore _store;
  final _log = Logger('AccountHub');
  final _sessionChanges = StreamController<void>.broadcast();
  final _updates = StreamController<SessionUpdate>.broadcast();
  Stream<SessionUpdate> get updates => _updates.stream;
  final _chatsTick = StreamController<void>.broadcast();
  List<StoredAccount> _accounts = [];
  bool _disposed = false;
  int _sessionRevision = 0;
  int get sessionRevision => _sessionRevision;
  Stream<void> get sessionChanges => _sessionChanges.stream;
  Outbox outbox(String id) => _active[id]!.outbox;
  AppDatabase database(String id) => _active[id]!.db;
  List<StoredAccount> get accounts => List.unmodifiable(_accounts);
  Iterable<AccountSession> get sessions => _active.values.map((s) => s.session);
  AccountSession? session(String id) => _active[id]?.session;
  AccountSession? get primarySession => sessions.firstOrNull;
  bool get hasAccounts => _accounts.isNotEmpty;
  bool get hasEnabledAccounts => _accounts.any((a) => a.enabled);
  Protocol protocol(ProtocolId id) =>
      _protocols[id] ?? (throw StateError('Unregistered protocol $id'));

  void _changed() {
    if (_disposed) return;
    _sessionRevision++;
    notifyListeners();
    _sessionChanges.add(null);
  }

  final visibility = ConversationVisibility();
  void setForeground(bool foreground) {
    visibility.foreground = foreground;
    for (final p in _protocols.values) {
      p.setForeground(foreground);
    }
  }

  Future<void> openSessions() => _storeLock.synchronized(() async {
    final loaded = await _store.loadAll();
    if (_store.lastLoadError != null && _accounts.isNotEmpty) return;
    _accounts = loaded;
    final identities = <AccountIdentity>{};
    final ids = <String>{};
    for (final account in accounts.where((a) => a.enabled)) {
      if (!ids.add(account.id) || !identities.add(account.identity)) continue;
      try {
        await _ensureSession(account);
      } catch (error, stack) {
        _log.severe('Unable to open account ${account.id}', error, stack);
      }
    }
    _changed();
  });

  Future<AccountSession> _ensureSession(StoredAccount account) async {
    final current = session(account.id);
    if (current != null) {
      if (current.account.protocol != account.protocol ||
          current.account.userId != account.userId) {
        throw StateError('Account identity changed');
      }
      current.updateAccount(account);
      return current;
    }
    final factory = protocol(account.protocol);
    final db = await _openDatabase(account.id);
    late final AccountSession opened;
    try {
      opened = await factory.openSession(account, db, visibility);
    } catch (_) {
      await db.close();
      rethrow;
    }
    final active = _ActiveAccount(opened, db);
    try {
      active.subscriptions.add(
        opened.changes.listen((_) {
          active.outbox.update();
          if (!_disposed) notifyListeners();
        }),
      );
      active.subscriptions.add(opened.updates.listen(_updates.add));
      for (final archived in [false, true]) {
        active.subscriptions.add(
          opened.conversations
              .watch(archived: archived)
              .listen(
                (rows) {
                  active.receive(archived, rows);
                  if (!_disposed) _chatsTick.add(null);
                },
                onError: (Object error, StackTrace stack) {
                  _log.warning(
                    'Inbox update failed for ${account.id}',
                    error,
                    stack,
                  );
                  active.receive(archived, active.inbox[archived] ?? const []);
                  if (!_disposed) _chatsTick.add(null);
                },
                onDone: () => active.receive(
                  archived,
                  active.inbox[archived] ?? const [],
                ),
              ),
        );
      }
      if (_disposed) throw StateError('Hub disposed');
      _active[account.id] = active;
      active.outbox.update();
      return opened;
    } catch (_) {
      await active.close();
      rethrow;
    }
  }

  Future<void> connectAll() async {
    for (final p in _protocols.values) {
      try {
        await p.start();
      } catch (error, stack) {
        _log.severe('Failed to start ${p.id}', error, stack);
        continue;
      }
      for (final s in sessions.where((s) => s.account.protocol == p.id)) {
        s.requestConnect();
      }
    }
    _syncAndroidKeepAlive();
  }

  Future<void> start() async {
    await openSessions();
    await connectAll();
  }

  Future<bool> addAndConnect(AccountConfig config) =>
      _storeLock.synchronized(() async {
        final stored = await _store.loadAll();
        if (_store.lastLoadError != null) {
          throw StateError('Account list unavailable');
        }
        final existing = stored
            .where((a) => a.identity == (config.protocol, config.userId))
            .firstOrNull;
        final next = StoredAccount(
          id: existing?.id ?? newAccountId(),
          config: config,
          displayName: existing?.displayName ?? '',
        );
        final previous = session(next.id);
        final active = await _ensureSession(next);
        var committed = false;
        try {
          if (!await active.connect()) return false;
          await _persist(next);
          committed = true;
          return true;
        } finally {
          if (!committed) {
            if (previous == null) {
              await _active.remove(next.id)?.close();
            } else if (existing != null) {
              active.updateAccount(existing);
            }
          }
          _syncAndroidKeepAlive();
          _changed();
        }
      });

  Future<void> _persist(StoredAccount account) async {
    await _store.upsert(account);
    final loaded = await _store.loadAll();
    if (_store.lastLoadError == null) {
      _accounts = loaded;
    } else {
      _accounts = [..._accounts.where((a) => a.id != account.id), account];
    }
    session(account.id)
        ?.updateAccount(_accounts.firstWhere((a) => a.id == account.id));
  }

  Future<void> updateAccount(StoredAccount account) =>
      _storeLock.synchronized(() async {
        final current = _accounts.firstWhere((a) => a.id == account.id);
        if (current.identity != account.identity ||
            current.enabled != account.enabled) {
          throw ArgumentError('Invalid account update');
        }
        await _persist(account);
        _changed();
      });

  Future<void> setEnabled(String id, bool enabled) =>
      _storeLock.synchronized(() async {
        final account = _accounts.where((a) => a.id == id).firstOrNull;
        if (account == null) return;
        if (account.enabled == enabled && (session(id) != null) == enabled) {
          return;
        }
        final updated = account.copyWith(enabled: enabled);
        try {
          if (enabled) {
            // A failed database or protocol open must not leave the switch on.
            final active = await _ensureSession(updated);
            try {
              await _persist(updated);
            } catch (_) {
              await _active.remove(id)?.close();
              rethrow;
            }
            active.requestConnect();
          } else {
            await _persist(updated);
            await _active.remove(id)?.close();
          }
        } finally {
          _syncAndroidKeepAlive();
          _changed();
        }
      });

  Future<bool> setDisplayName(String id, String name) async {
    final account = _accounts.where((a) => a.id == id).firstOrNull;
    if (account == null) return false;
    await updateAccount(account.copyWith(displayName: name.trim()));
    return await session(id)?.publishDisplayName(name.trim()) ?? true;
  }

  Future<bool> removeAccount(String id, {bool unregisterOnServer = false}) =>
      _storeLock.synchronized(() async {
        if (unregisterOnServer && !(await session(id)?.unregister() ?? false)) {
          return false;
        }
        await _store.remove(id);
        _accounts = _accounts.where((a) => a.id != id).toList();
        try {
          await _active.remove(id)?.close();
        } finally {
          _syncAndroidKeepAlive();
          _changed();
        }
        return true;
      });
  void _syncAndroidKeepAlive() {
    if (!AndroidKeepAlive.isSupported) return;
    if (hasEnabledAccounts) {
      unawaited(AndroidKeepAlive.start());
    } else {
      unawaited(AndroidKeepAlive.stop());
    }
  }

  Future<List<AccountChat>> snapshotChats({bool archivedOnly = false}) async {
    final rows = <AccountChat>[];
    final seen = <ChatRef>{};
    final enabled = {
      for (final a in accounts)
        if (a.enabled) a.id: a,
    };
    for (final active in _active.values.toList()) {
      final s = active.session;
      final account = enabled[s.account.id];
      if (account == null) continue;
      await active.ready[archivedOnly]!.future;
      final list = active.inbox[archivedOnly] ?? const <Conversation>[];
      if (!identical(session(account.id), s)) continue;
      for (final c in list) {
        final row = AccountChat(account: account, chat: c);
        if (seen.add(row.ref)) rows.add(row);
      }
    }
    rows.sort((a, b) {
      final ap = a.chat.pinned ? 1 : 0;
      final bp = b.chat.pinned ? 1 : 0;
      if (ap != bp) return bp.compareTo(ap);
      final byTime = b.chat.lastActivity.compareTo(a.chat.lastActivity);
      return byTime != 0 ? byTime : a.ref.key.compareTo(b.ref.key);
    });
    return rows;
  }

  Stream<List<AccountChat>> watchMergedChats({bool archivedOnly = false}) =>
      watchSnapshots(() => snapshotChats(archivedOnly: archivedOnly), [
        _chatsTick.stream,
        sessionChanges,
      ]);

  @override
  void dispose() {
    _disposed = true;
    final closing = _active.values.toList();
    _active.clear();
    unawaited(_shutdown(closing));
    super.dispose();
  }

  Future<void> _shutdown(List<_ActiveAccount> closing) async {
    try {
      await Future.wait(closing.map((a) => a.close()));
    } finally {
      for (final p in _protocols.values) {
        p.dispose();
      }
      await _sessionChanges.close();
      await _chatsTick.close();
      await _updates.close();
    }
  }
}

/// Only the latest snapshot may publish. Disabling an account invalidates
/// reads still waiting for that account's first database result.
Stream<T> watchSnapshots<T>(
  Future<T> Function() load,
  List<Stream<void>> changes,
) => Stream.multi((out) {
  var generation = 0;
  Future<void> emit() async {
    final current = ++generation;
    try {
      final rows = await load();
      if (current == generation) out.add(rows);
    } catch (error, stack) {
      if (current == generation) out.addError(error, stack);
    }
  }

  final subscriptions = [
    for (final stream in changes) stream.listen((_) => emit()),
  ];
  out.onCancel = () async {
    generation++;
    await Future.wait(subscriptions.map((s) => s.cancel()));
  };
  unawaited(emit());
});

AccountHub? _hubSingleton;

AccountHub get accountHub {
  final h = _hubSingleton;
  if (h == null) throw StateError('AccountHub not started');
  return h;
}

void installAccountHub(AccountHub hub) => _hubSingleton = hub;

AccountSession sessionForChat(String key) {
  final ref = ChatRef.tryParse(key);
  if (ref == null) {
    throw ArgumentError.value(key, 'key', 'expected a conversation key');
  }
  final owner = accountHub.session(ref.accountId);
  if (owner == null) throw StateError('No active session for ${ref.accountId}');
  return owner;
}

Timeline timelineFor(String key) =>
    sessionForChat(key).timeline(ChatRef.tryParse(key)!.conversationId);

MessagingService messagingFor(String key, {SendOptions? options}) =>
    sessionForChat(key)
        .messaging(ChatRef.tryParse(key)!.conversationId, options: options);
({AppDatabase db, String id}) localChat(String key) {
  final chat = ChatRef.tryParse(key)!;
  return (db: accountHub.database(chat.accountId), id: chat.conversationId);
}
