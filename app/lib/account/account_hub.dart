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
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/persistence/account/storage_usage.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/protocols/protocol.dart';

class _ActiveAccount {
  _ActiveAccount(this.session, this.db);
  Outbox get outbox => session.outbox;
  final AccountSession session;
  final AccountDatabase db;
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
    for (final init in ready.values) {
      if (!init.isCompleted) init.complete();
    }
    await closeSessionResources([
      outbox.close,
      for (final sub in subscriptions) sub.cancel,
      session.dispose,
      db.close,
    ]);
  }
}

/// Opens and closes account sessions, their subscriptions and their databases.
class AccountHub extends ChangeNotifier {
  AccountHub({
    required List<Protocol> protocols,
    AccountsDao? store,
    this._cacheLimitMb = defaultCacheLimitMb,
    Future<AccountDatabase> Function(String)? openDatabase,
  }) : _protocols = {for (final p in protocols) p.id: p},
       _accountsDao = store,
       _openDatabase =
           openDatabase ?? ((id) => openAccountDatabase(accountId: id)) {
    if (_protocols.length != protocols.length) {
      throw ArgumentError('Duplicate protocol');
    }
  }

  final Future<AccountDatabase> Function(String) _openDatabase;
  final Map<ProtocolId, Protocol> _protocols;
  final _active = <String, _ActiveAccount>{};
  final _storeLock = Lock();
  final AccountsDao? _accountsDao;
  late final AccountsDao _store = _accountsDao ?? globalDatabase.accountsDao;
  final _log = Logger('AccountHub');
  final _sessionChanges = StreamController<void>.broadcast();
  final _updates = StreamController<SessionUpdate>.broadcast();
  Stream<SessionUpdate> get updates => _updates.stream;
  final _chatsTick = StreamController<void>.broadcast();
  ({int enabled, int connected})? _lastAndroidKeepAliveStatus;
  List<StoredAccount> _accounts = [];
  bool _disposed = false;
  int _sessionRevision = 0;
  int get sessionRevision => _sessionRevision;

  /// Signals changes that require consumers to rebind account subscriptions.
  Stream<void> get sessionChanges => _sessionChanges.stream;
  Outbox outbox(String id) => _active[id]!.outbox;

  /// Returns the database owned by the active session for [id].
  ///
  /// The hub closes it on disable. Callers must not close it themselves.
  AccountDatabase database(String id) => _active[id]!.db;
  List<StoredAccount> get accounts => List.unmodifiable(_accounts);
  Iterable<AccountSession> get sessions => _active.values.map((s) => s.session);

  /// Returns the active session for local account [id], or null while inactive.
  AccountSession? session(String id) => _active[id]?.session;
  AccountSession? get primarySession => sessions.firstOrNull;
  bool get hasAccounts => _accounts.isNotEmpty;
  bool get hasEnabledAccounts => _accounts.any((a) => a.enabled);

  /// Accounts covered by the Android keepalive service.
  ///
  /// Enabled accounts include every protocol, matching the service's
  /// `hasEnabledAccounts` start/stop condition. Connected counts only live
  /// sessions whose own protocol reports `connected`.
  ({int enabled, int connected}) get androidKeepAliveStatus {
    final enabledIds = <String>{
      for (final account in _accounts)
        if (account.enabled) account.id,
    };
    final connected = _active.entries
        .where(
          (entry) =>
              enabledIds.contains(entry.key) &&
              entry.value.session.status == ConnectionStatus.connected,
        )
        .length;
    return (enabled: enabledIds.length, connected: connected);
  }

  Protocol protocol(ProtocolId id) =>
      _protocols[id] ?? (throw StateError('Unregistered protocol $id'));

  void _changed() {
    if (_disposed) return;
    _sessionRevision++;
    notifyListeners();
    _sessionChanges.add(null);
  }

  /// Invalidate the inbox and session consumers as soon as the database stops
  /// being available. Disconnecting the protocol can span many UI frames.
  Future<void> _closeSession(String id) async {
    final closing = _active.remove(id);
    _changed();
    await closing?.close();
  }

  final visibility = ConversationVisibility();

  int _cacheLimitMb;
  Timer? _cacheTimer;
  final _usage = <String, CacheUsage>{};

  void _scheduleCacheSweep() {
    if (_disposed) return;
    _cacheTimer ??= Timer(const Duration(seconds: 2), () {
      _cacheTimer = null;
      unawaited(
        _storeLock.synchronized(_sweepCaches).catchError((
          Object error,
          StackTrace stack,
        ) {
          _log.warning('Cache cleanup failed', error, stack);
        }),
      );
    });
  }

  /// Applies the shared cache budget in MiB across enabled and disabled
  /// accounts.
  Future<void> setCacheLimitMb(int limit) => _storeLock.synchronized(() async {
    RangeError.checkValueInInterval(limit, 1, maxCacheLimitMb);
    _cacheLimitMb = limit;
    _usage.clear();
    await _sweepCaches();
  });

  Future<T> _withDatabase<T>(
    String id,
    Future<T> Function(AccountDatabase) use,
  ) async {
    final active = _active[id];
    final db = active?.db ?? await _openDatabase(id);
    try {
      return await use(db);
    } finally {
      if (active == null) await db.close();
    }
  }

  Future<Map<Account, AccountStorage>> storageUsage() =>
      _storeLock.synchronized(
        () async => {
          for (final account in _accounts)
            account: await _withDatabase(account.id, (db) async {
              final usage = _usage[account.id] = await cacheUsage(db);
              return inspectStorage(db, account.protocol, mediaStore, usage);
            }),
        },
      );

  Future<bool> clearSelectedStorage(Map<Account, AccountStorage> selection) =>
      _storeLock.synchronized(() async {
        var complete = true;
        for (final entry in selection.entries) {
          final account = entry.key;
          if (!_accounts.any(
            (a) =>
                a.id == account.id &&
                a.identity == (account.protocol, account.userId),
          )) {
            complete = false;
            continue;
          }
          _usage.remove(account.id);
          final cleared = await _withDatabase(
            account.id,
            (db) => clearStorage(
              db,
              account.protocol,
              mediaStore,
              entry.value.files,
              clearCache: entry.value.cache.keys,
            ),
          );
          if (!cleared) complete = false;
        }
        return complete;
      });

  Future<void> _sweepCaches() async {
    if (_disposed) return;
    final ids = {for (final a in _accounts) a.id};
    _usage.removeWhere((id, _) => !ids.contains(id));
    Future<void> visit(String id, {CacheGroup? group, int bytes = 0}) =>
        _withDatabase(id, (db) async {
          if (group != null) await group.evict(db, bytes);
          _usage[id] = await cacheUsage(db);
        });

    // Disabled accounts consume space too. Reading their DB never starts a
    // session. Their usage stays valid until the account is opened again.
    for (final id in ids) {
      if (_disposed) return;
      if (!_active.containsKey(id) && _usage.containsKey(id)) continue;
      try {
        await visit(id);
      } catch (error, stack) {
        _usage.remove(id);
        _log.warning('Cannot read cache usage for $id', error, stack);
      }
    }
    if (_disposed) return;
    await enforceCacheLimit(
      _usage,
      _cacheLimitMb * bytesPerMb,
      (id, group, bytes) => visit(id, group: group, bytes: bytes),
    );
  }

  void setForeground(bool foreground) {
    visibility.foreground = foreground;
    if (foreground) {
      for (final session in sessions) {
        unawaited(session.outbox.schedule.refresh());
      }
    }
    for (final p in _protocols.values) {
      p.setForeground(foreground);
    }
  }

  /// Restores enabled accounts and opens their stores before network startup.
  ///
  /// Startup uses [strict] so an unreadable profile goes to retry instead
  /// of looking like a new installation.
  Future<void> openSessions({bool strict = false}) => _storeLock.synchronized(
    () async {
      final loaded = await _store.loadAll();
      if (strict && _store.lastLoadError != null) {
        throw StateError('Unable to read accounts');
      }
      if (_store.lastLoadError != null && _accounts.isNotEmpty) return;
      _accounts = loaded;
      _scheduleCacheSweep();
      final identities = <AccountIdentity>{};
      final ids = <String>{};
      for (final account in accounts.where((a) => a.enabled)) {
        if (!ids.add(account.id) || !identities.add(account.identity)) continue;
        try {
          await _ensureSession(account);
        } catch (error, stack) {
          if (strict) rethrow;
          _log.severe('Unable to open account ${account.id}', error, stack);
        }
      }
      _changed();
    },
  );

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
    db.onCacheWrite = _scheduleCacheSweep;
    _usage.remove(account.id);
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
          _syncAndroidKeepAliveStatus();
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
      if (!active.outbox.online) unawaited(active.outbox.schedule.refresh());
      return opened;
    } catch (_) {
      await active.close();
      rethrow;
    }
  }

  /// Starts each protocol and requests connections for its open sessions.
  ///
  /// Completion signals that the requests were issued. Observe each session’s
  /// [AccountSession.status] for the connection outcome.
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

  /// Restores local sessions before scheduling their network connections.
  Future<void> start() async {
    await openSessions();
    await connectAll();
  }

  /// Connects with [config] and saves the account only after a successful
  /// login.
  ///
  /// Reuses the local ID for the same protocol and user. A rejected login
  /// returns false and restores any previous session configuration. Throws
  /// [StateError] if the stored account list cannot be read.
  Future<bool> addAndConnect(
    AccountConfig config, {
    Future<void> Function(AccountDatabase db, StoredAccount account)?
    beforeConnect,
  }) => _storeLock.synchronized(() async {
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
      await beforeConnect?.call(database(next.id), next);
      if (!await active.connect()) return false;
      await _persist(next);
      committed = true;
      return true;
    } finally {
      _syncAndroidKeepAlive();
      if (!committed && previous == null) {
        await _closeSession(next.id);
      } else {
        if (!committed && existing != null) active.updateAccount(existing);
        _changed();
      }
    }
  });

  Future<void> _persist(StoredAccount account) async {
    await _store.upsert(account);
    final loaded = await _store.loadAll();
    if (_store.lastLoadError == null) {
      _accounts = loaded;
      _scheduleCacheSweep();
    } else {
      _accounts = [..._accounts.where((a) => a.id != account.id), account];
    }
    session(account.id)
        ?.updateAccount(_accounts.firstWhere((a) => a.id == account.id));
  }

  /// Merge only the edited fields after preceding account writes have finished.
  /// Use [setEnabled] for changes that open or close a session.
  Future<void> updateAccount(
    String id, {
    AccountConfig? config,
    String? displayName,
  }) => _storeLock.synchronized(() async {
    final current = _accounts.firstWhere((a) => a.id == id);
    final updated = current.copyWith(config: config, displayName: displayName);
    if (current.identity != updated.identity) {
      throw ArgumentError('Invalid account update');
    }
    await _persist(updated);
    _changed();
  });

  /// Runs [action] with exclusive access to the account database.
  ///
  /// A disabled account stays offline. An enabled account reconnects even
  /// after a failure, unless [leaveDisabled] accepts the successful result.
  Future<T> migrateOffline<T>(
    StoredAccount account,
    Future<T> Function(AccountDatabase) action, {
    bool Function(T)? leaveDisabled,
  }) => _storeLock.synchronized(() async {
    final id = account.id;
    final current = _accounts.where((a) => a.id == id).firstOrNull;
    if (current == null ||
        current.identity != account.identity ||
        current.enabled != account.enabled) {
      throw StateError('Account unavailable');
    }
    _usage.remove(id);
    _scheduleCacheSweep();
    var resume = current.enabled;
    try {
      await _closeSession(id);
      final db = await _openDatabase(id);
      try {
        final result = await action(db);
        if (resume && leaveDisabled?.call(result) == true) {
          await _persist(current.copyWith(enabled: false));
          resume = false;
        }
        return result;
      } finally {
        await db.close();
      }
    } finally {
      if (resume && !_disposed) {
        (await _ensureSession(current)).requestConnect();
      }
      _syncAndroidKeepAlive();
      _changed();
    }
  });

  /// Opens or closes the session for [id] while retaining its local history.
  ///
  /// Enabling schedules a connection after the account is saved. An unknown
  /// [id] has no effect.
  Future<void> setEnabled(String id, bool enabled) =>
      _storeLock.synchronized(() async {
        final account = _accounts.where((a) => a.id == id).firstOrNull;
        if (account == null) return;
        if (account.enabled == enabled && (session(id) != null) == enabled) {
          return;
        }
        final updated = account.copyWith(enabled: enabled);
        if (!enabled) {
          await _persist(updated);
          // The last write may still be waiting for the scheduled sweep.
          _usage.remove(id);
          _scheduleCacheSweep();
          _syncAndroidKeepAlive();
          return _closeSession(id);
        }
        // A failed database or protocol open must not leave the switch on.
        final active = await _ensureSession(updated);
        try {
          await _persist(updated);
        } catch (_) {
          await _closeSession(id);
          rethrow;
        }
        try {
          active.requestConnect();
        } finally {
          _syncAndroidKeepAlive();
          _changed();
        }
      });

  /// Saves [name] locally before publishing it to an active session.
  ///
  /// A failed publication leaves the local change in place.
  Future<bool> setDisplayName(String id, String name) async {
    if (!_accounts.any((a) => a.id == id)) return false;
    final trimmed = name.trim();
    await updateAccount(id, displayName: trimmed);
    return await session(id)?.publishDisplayName(trimmed) ?? true;
  }

  /// Removes local credentials and closes the session, leaving history on disk.
  ///
  /// If [unregisterOnServer] is requested, a missing session or rejected server
  /// operation returns false and leaves the local account intact.
  Future<bool> removeAccount(String id, {bool unregisterOnServer = false}) =>
      _storeLock.synchronized(() async {
        if (unregisterOnServer && !(await session(id)?.unregister() ?? false)) {
          return false;
        }
        await _store.remove(id);
        _accounts = _accounts.where((a) => a.id != id).toList();
        _usage.remove(id);
        _syncAndroidKeepAlive();
        await _closeSession(id);
        return true;
      });
  void _syncAndroidKeepAlive() {
    if (!AndroidKeepAlive.isSupported || _disposed) return;
    if (!hasEnabledAccounts) {
      _lastAndroidKeepAliveStatus = null;
      unawaited(AndroidKeepAlive.stop());
      return;
    }
    final status = androidKeepAliveStatus;
    _lastAndroidKeepAliveStatus = status;
    unawaited(
      AndroidKeepAlive.start(
        enabledAccounts: status.enabled,
        connectedAccounts: status.connected,
      ),
    );
  }

  /// Pushes only changed counts to an already-running service. Session
  /// `changes` can fire for non-connection updates, so equal counts are
  /// deliberately dropped here.
  void _syncAndroidKeepAliveStatus() {
    if (!AndroidKeepAlive.isSupported || _disposed) return;
    if (!hasEnabledAccounts) return;
    final status = androidKeepAliveStatus;
    if (status == _lastAndroidKeepAliveStatus) return;
    _lastAndroidKeepAliveStatus = status;
    unawaited(
      AndroidKeepAlive.updateStatus(
        enabledAccounts: status.enabled,
        connectedAccounts: status.connected,
      ),
    );
  }

  /// Merges enabled accounts after their first inbox snapshots arrive.
  ///
  /// Excludes sessions replaced during the wait. Pinned chats come first,
  /// followed by most recent activity with a stable account and chat
  /// tie-breaker.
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

  /// Publishes the latest merged inbox when sessions or their chat lists
  /// change.
  Stream<List<AccountChat>> watchMergedChats({bool archivedOnly = false}) =>
      watchSnapshots(() => snapshotChats(archivedOnly: archivedOnly), [
        _chatsTick.stream,
        sessionChanges,
      ]);

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cacheTimer?.cancel();
    super.dispose();
    _shutdownFuture = _storeLock.synchronized(() {
      final closing = _active.values.toList();
      _active.clear();
      _accounts = [];
      return _shutdown(closing);
    });
  }

  Future<void>? _shutdownFuture;
  Future<void> shutdown() {
    dispose();
    return _shutdownFuture!;
  }

  Future<void> _shutdown(List<_ActiveAccount> closing) async {
    await closeSessionResources([
      () async {
        await Future.wait(closing.map((a) => a.close()));
      },
      for (final protocol in _protocols.values) protocol.dispose,
      _sessionChanges.close,
      _chatsTick.close,
      _updates.close,
    ]);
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

Future<void> closeAccountHub() async {
  final hub = _hubSingleton;
  if (hub == null) return;
  try {
    await hub.shutdown();
  } finally {
    // A disposed hub owns a terminal future. A later cleanup attempt must
    // not replay its failure forever.
    if (identical(hub, _hubSingleton)) _hubSingleton = null;
  }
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

MediaCacheDao? mediaCacheFor(String? key) {
  final ref = ChatRef.tryParse(key);
  return ref == null
      ? null
      : _hubSingleton?._active[ref.accountId]?.db.mediaCache;
}

Timeline timelineFor(String key) =>
    sessionForChat(key).timeline(ChatRef.tryParse(key)!.conversationId);

/// Attachments and stickers share the same automatic download policy.
Future<({Timeline timeline, int maxBytes})?> automaticMediaPreview(
  String? key,
  ChatMessage message,
) async {
  if (key == null) return null;
  final maxBytes = await loadPreviewMaxFileSize();
  if (maxBytes <= 0) return null;
  final timeline = await automaticPreviewTimeline(key, message);
  return timeline == null ? null : (timeline: timeline, maxBytes: maxBytes);
}

/// A preview must stay on the session and conversation that authorized it.
Future<Timeline?> automaticPreviewTimeline(
  String? key,
  ChatMessage? message, {
  PreviewResource resource = PreviewResource.attachment,
}) async {
  final ref = ChatRef.tryParse(key);
  if (ref == null ||
      message == null ||
      message.retracted ||
      message.conversationId != ref.conversationId) {
    return null;
  }
  final session = accountHub.session(ref.accountId);
  if (session == null) return null;
  try {
    final timeline = session.timeline(ref.conversationId);
    if (await timeline.allowsAutomaticPreviews(message, resource: resource) &&
        identical(session, accountHub.session(ref.accountId))) {
      return timeline;
    }
  } catch (_) {
    // Missing room state or an account closing must not start a request.
  }
  return null;
}

MessagingService messagingFor(String key, {SendOptions? options}) =>
    sessionForChat(key)
        .messaging(ChatRef.tryParse(key)!.conversationId, options: options);
({AccountDatabase db, String id}) localChat(String key) {
  final chat = ChatRef.tryParse(key)!;
  return (db: accountHub.database(chat.accountId), id: chat.conversationId);
}
