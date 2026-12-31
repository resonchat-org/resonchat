// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Live harness for the two-party and ten-person XMPP scenarios.
//
// It drives the real ResonChat services (XmppProtocol -> XmppSession ->
// inbound pipeline, messaging, outbound archive and MUC), keeps each test
// account's client state in a disposable directory and never contains or
// prints credentials. Opt-in and safety validation live in xmpp_live_plan.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart'
    show JID, RosterManager, RoomMember, rosterManager;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart'
    show NoopWakeScheduler;
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart'
    show SendReview;
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart'
    show ChatTrackConfirm, XmppSendOptions;
import 'package:resonchat/protocols/xmpp/muc/private_message.dart'
    show StoredRoomRoute;
import 'package:resonchat/protocols/xmpp/rooms.dart' show DestroyRoomResult;
import 'package:resonchat/protocols/xmpp/session.dart'
    show XmppProtocol, XmppSession;
import 'package:resonchat/security/vault.dart';

import 'xmpp_live_plan.dart';

/// File envelope store inside the disposable test-state directory. The
/// envelope and the mock keystore state are persisted together so a later run
/// can reopen the same test devices; the host keystore is never touched.
class _FileEnvelopeStore implements EnvelopeStore {
  _FileEnvelopeStore(this.file);
  final File file;

  @override
  Future<String?> read() async =>
      await file.exists() ? file.readAsString() : null;

  @override
  Future<void> replace(String? expected, String next) async {
    final current = await read();
    if (current != expected) throw StateError('Key envelope conflict');
    await file.parent.create(recursive: true);
    await file.writeAsString(next, flush: true);
    await _restrict(file.path, '600');
  }
}

/// Thrown after a required check failed; the failure is already recorded.
class LiveAbort implements Exception {
  LiveAbort(this.step);
  final String step;
  @override
  String toString() => 'LiveAbort($step)';
}

/// One named verification result in the run summary.
class LiveCheck {
  const LiveCheck(this.name, this.ok, this.detail);
  final String name;
  final bool ok;
  final String detail;
}

/// One connected test account plus its isolated database.
class LiveClient {
  LiveClient({
    required this.account,
    required this.slot,
    required this.jid,
    required this.session,
    required this.db,
  }) : nick = account;

  /// Bare localpart, e.g. `test11`.
  final String account;

  /// Local test-state slot. One account may have more than one independent
  /// client installation (for example a second device that only ever receives
  /// from its account archive). The slot names its database, test keystore
  /// keys and reports; it is never part of the JID.
  final String slot;

  /// Report label; equals [account] for the ordinary single-device client.
  String get label => slot;

  /// Full bare JID, e.g. `test11@resonchat.test`.
  final String jid;

  /// MUC nickname. Unique within the test room.
  final String nick;
  final XmppSession session;
  final AccountDatabase db;

  /// Inbound events observed on the app pipeline for this client.
  final List<LiveInbound> inbound = [];
  StreamSubscription<InboundMessage>? _inboundSub;

  void bindInbound() {
    _inboundSub ??= session.xmpp.inbound.listen((message) {
      inbound.add(_toInbound(label, message));
    });
  }

  Future<void> cancelInbound() async {
    await _inboundSub?.cancel();
    _inboundSub = null;
  }
}

LiveInbound _toInbound(String account, InboundMessage message) => LiveInbound(
  account: account,
  from: message.from.toString(),
  body: message.body,
  type: message.type,
  fromArchive: message.fromArchive,
  catchUp: message.catchUp,
  archivePurpose: message.archivePurpose?.name,
  track: message.track?.stored ?? '',
  decryptionFailed: message.encryptionError != null,
  carbon: message.isCarbonCopy,
  stanzaId: message.stanzaId ?? '',
  originId: message.originId ?? '',
  roomStanzaId: message.roomStanzaId ?? '',
);

LiveRow _toRow(String account, Message message) => LiveRow(
  account: account,
  chat: message.chatJid,
  body: message.body,
  sender: message.sender,
  encMode: message.encMode,
  incoming: message.incoming,
  stanzaId: message.stanzaId,
  mucRoute: message.mucRoute,
  roomStanzaId: message.roomStanzaId,
  privateNick: message.privateRecipient?.nick ?? '',
  replyTo: message.replyTo,
);

bool _memberPresent(RoomMember member) =>
    const {'moderator', 'participant', 'visitor'}.contains(member.role.value);

/// Owns the test protocol, clients and checks for one scenario run.
class LiveHarness {
  LiveHarness._({
    required this.config,
    required this.protocol,
    required this.prefs,
    required this.l10n,
    required this.stateDir,
    required this.secureFile,
  });

  final LiveRunConfig config;
  final XmppProtocol protocol;
  final GlobalDatabase prefs;
  final AppLocalizations l10n;
  final Directory stateDir;
  final File secureFile;

  final Map<String, LiveClient> _clients = {};
  final List<LiveCheck> checks = [];
  final DateTime _startedAt = DateTime.now();
  int _skipped = 0;

  String _elapsed() {
    final ms = DateTime.now().difference(_startedAt).inMilliseconds;
    return '+${(ms / 1000).toStringAsFixed(1)}s';
  }

  /// Prepares isolated client state. Does not connect or read credentials
  /// beyond the already validated [LiveRunConfig].
  static Future<LiveHarness> start(LiveRunConfig config) async {
    if (!config.ready || config.password == null) {
      throw StateError('LiveConfig is not ready: ${config.problem}');
    }
    // Each account intentionally owns a separate database file; this is the
    // expected multi-account shape, not a shared-executor race.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final stateDir = Directory(config.stateDir);
    await stateDir.create(recursive: true);
    await _restrict(stateDir.path, '700');
    final secureFile = File('${stateDir.path}/secure.json');
    final seed = <String, String>{};
    if (await secureFile.exists()) {
      try {
        final decoded = jsonDecode(await secureFile.readAsString());
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            seed['${entry.key}'] = '${entry.value}';
          }
        }
      } catch (_) {
        // A corrupt local test keystore is not a reason to use the host one.
        // The run reports device-store failures and the README explains how to
        // remove the disposable state directory.
      }
    }
    FlutterSecureStorage.setMockInitialValues(seed);

    Logger.root.level = Level.WARNING;
    Logger.root.onRecord.listen((record) {
      if (record.level >= Level.SEVERE) {
        // ignore: avoid_print
        print('[xmpp-live log] ${record.loggerName}: ${record.message}');
      }
    });

    Vault.instance = Vault(
      _FileEnvelopeStore(File('${stateDir.path}/envelope.json')),
    );
    await Vault.instance.initialize();
    // The vault creates its device key on first use; keep it with the mock
    // keystore state so the next run can decrypt the persisted device blobs.
    await _writeSecureFile(secureFile);

    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);

    final protocol = XmppProtocol(wakeScheduler: NoopWakeScheduler());
    final l10n = lookupAppLocalizations(const Locale('en'));
    return LiveHarness._(
      config: config,
      protocol: protocol,
      prefs: prefs,
      l10n: l10n,
      stateDir: stateDir,
      secureFile: secureFile,
    );
  }

  String get domain => config.domain;
  Iterable<LiveClient> get clients => _clients.values;

  // --- reporting -----------------------------------------------------------

  void pass(String name, [String detail = '']) {
    checks.add(LiveCheck(name, true, detail));
    // ignore: avoid_print
    print('PASS  ${_elapsed()} $name${detail.isEmpty ? '' : ' — $detail'}');
  }

  void fail(String name, [String detail = '']) {
    checks.add(LiveCheck(name, false, detail));
    // ignore: avoid_print
    print('FAIL  ${_elapsed()} $name${detail.isEmpty ? '' : ' — $detail'}');
  }

  void check(String name, bool ok, [String detail = '']) {
    if (ok) {
      pass(name, detail);
    } else {
      fail(name, detail);
    }
  }

  /// Records an explicitly unavailable coverage item without pretending it
  /// passed and without treating a non-required capability as a failure.
  void skip(String name, String reason) {
    _skipped++;
    // ignore: avoid_print
    print('SKIP  ${_elapsed()} $name — $reason');
  }

  void recordUnexpected(Object error, StackTrace stack) {
    final firstFrames = stack
        .toString()
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .take(6)
        .join('\n');
    fail('unexpected error', '$error\n$firstFrames');
  }

  /// Fails the test when any recorded check failed.
  void verify() {
    final failed = checks.where((check) => !check.ok).toList();
    final passed = checks.length - failed.length;
    // ignore: avoid_print
    print(
      '[xmpp-live] SUMMARY run=${config.runId} passed=$passed '
      'failed=${failed.length} skipped=$_skipped'
      '${failed.isEmpty ? '' : ' FAILED: ${failed.map((c) => c.name).join(' | ')}'}',
    );
    expect(
      failed,
      isEmpty,
      reason: 'failed live checks: ${failed.map((c) => c.name).join(', ')}',
    );
  }

  // --- clients -------------------------------------------------------------

  /// Removes the disposable local state of one slot (never server data).
  ///
  /// Used for the archive-only receiver so it is a fresh installation with no
  /// earlier warm-up history: the offline messages are then its first classic
  /// and PQ messages, which makes one-time prekey use deterministic.
  Future<void> resetClientSlot(String slot) async {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$').hasMatch(slot)) {
      throw ArgumentError.value(slot, 'slot');
    }
    if (_clients.containsKey(slot)) {
      throw StateError('client $slot is open; dispose it before resetting');
    }
    final dir = Directory('${stateDir.path}/$slot');
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  Future<LiveClient> openClient(String account, {String? slot}) async {
    final key = slot ?? account;
    if (_clients.containsKey(key)) {
      throw StateError('client $key already open');
    }
    final dir = Directory('${stateDir.path}/$key');
    await dir.create(recursive: true);
    await _restrict(dir.path, '700');
    final db = AccountDatabase(NativeDatabase(File('${dir.path}/db.sqlite3')));
    final stored = StoredAccount(
      id: 'live-$key',
      config: XmppConfig(
        config.jidFor(account),
        config.password!,
        config.domain,
      ),
      displayName: 'XMPP live $key',
    );
    final session = await protocol.openSession(
      stored,
      db,
      ConversationVisibility(),
    );
    // The run decides when an account goes offline and comes back. Letting
    // the production controller auto-reconnect would race that measurement.
    session.xmpp.onStreamLost = null;
    final client = LiveClient(
      account: account,
      slot: key,
      jid: config.jidFor(account),
      session: session,
      db: db,
    );
    client.bindInbound();
    _clients[key] = client;
    return client;
  }

  Future<void> connectClient(
    LiveClient client, {
    String action = 'connected',
  }) async {
    final ok = await client.session.connect();
    if (!ok) {
      fail(
        '${client.label} $action',
        '${client.session.xmpp.lastFailure ?? 'unknown failure'}',
      );
      throw LiveAbort('${client.label} $action');
    }
    await waitForCheck(
      '${client.label} bootstrap ready after $action',
      () async =>
          client.session.outboxReady &&
          client.session.xmpp.state == ConnectionStatus.connected,
      diagnose: () async =>
          'state=${client.session.xmpp.state} '
          'outboxReady=${client.session.outboxReady} '
          'failure=${client.session.xmpp.lastFailure}',
    );
    pass(
      '${client.label} $action',
      'jid=${client.session.xmpp.myJid} '
          'omemo=${client.session.xmpp.omemoPubSub != null} '
          'pq=${client.session.xmpp.pqOmemo?.ready ?? false}',
    );
    await persistSecureStorage();
  }

  Future<void> disconnectClient(LiveClient client) async {
    await client.session.xmpp.disconnect();
    await waitForCheck(
      '${client.label} offline',
      () async => client.session.xmpp.state == ConnectionStatus.disconnected,
      timeout: const Duration(seconds: 15),
      diagnose: () async => 'state=${client.session.xmpp.state}',
    );
  }

  Future<void> persistSecureStorage() async {
    await _writeSecureFile(secureFile);
  }

  // --- bounded waits and observation --------------------------------------

  Future<void> waitForCheck(
    String name,
    Future<bool> Function() condition, {
    Future<String> Function()? diagnose,
    Duration? timeout,
  }) async {
    final deadline = DateTime.now().add(timeout ?? config.timeout);
    Object? lastError;
    while (DateTime.now().isBefore(deadline)) {
      try {
        if (await condition()) {
          pass(name);
          return;
        }
      } catch (error) {
        lastError = error;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    String detail;
    try {
      detail = await diagnose?.call() ?? 'condition stayed false';
    } catch (error) {
      detail = 'diagnostic failed: $error';
    }
    if (lastError != null) detail = '$detail; last error: $lastError';
    fail(name, detail);
    throw LiveAbort(name);
  }

  /// A deliberate observation window after an expected state, to catch late
  /// duplicates or messages leaking to a conversation that must stay silent.
  Future<void> observe() async {
    // ignore: avoid_print
    print(
      '[xmpp-live] observation window ${config.observation.inSeconds}s — '
      'watching for late duplicates or leaks',
    );
    await Future<void>.delayed(config.observation);
  }

  // --- rows and diagnostics ------------------------------------------------

  Future<List<LiveRow>> allRows(LiveClient client) async {
    final raw = await client.db.select(client.db.messages).get();
    return [for (final message in raw) _toRow(client.label, message)];
  }

  Future<String> describeMarkers(
    List<LiveClient> clients,
    List<String> markers,
  ) async {
    final parts = <String>[];
    for (final client in clients) {
      final rows = await allRows(client);
      final counts = [for (final marker in markers) liveRowCount(rows, marker)];
      final archives = [
        for (final marker in markers)
          '${liveInboundForMarker(client.inbound, marker).length}'
              '${liveSawCatchUp(client.inbound, marker) ? 'c' : ''}',
      ];
      parts.add(
        '${client.label}: rows=$counts inbound=$archives '
        'state=${client.session.xmpp.state}',
      );
    }
    return parts.join('; ');
  }

  Future<void> waitForMarkers(
    List<LiveClient> clients,
    List<String> markers, {
    required String label,
    Duration? timeout,
  }) async {
    await waitForCheck(
      '$label: marker(s) stored on all ${clients.length} client(s)',
      () async {
        for (final client in clients) {
          final rows = await allRows(client);
          for (final marker in markers) {
            if (liveRowCount(rows, marker) < 1) return false;
          }
        }
        return true;
      },
      diagnose: () => describeMarkers(clients, markers),
      timeout: timeout,
    );
  }

  /// Checks each expected marker is present exactly once, on the expected
  /// track, on every supplied client (sender and receiver).
  Future<void> verifyStableCopies(
    List<LiveClient> clients,
    Map<String, String> expectedTrackByMarker, {
    required String label,
  }) async {
    final markers = expectedTrackByMarker.keys.toList();
    for (final client in clients) {
      final rows = await allRows(client);
      final copies = liveSingleCopyViolations(rows, markers);
      check(
        '${client.label}: $label — each marker appears exactly once',
        copies.isEmpty,
        copies.isEmpty ? '${markers.length} marker(s)' : copies.join(', '),
      );
      final tracks = liveTrackViolations(rows, expectedTrackByMarker);
      check(
        '${client.label}: $label — expected protection',
        tracks.isEmpty,
        tracks.isEmpty
            ? expectedTrackByMarker.values.toSet().join('/')
            : tracks.join(', '),
      );
    }
  }

  // --- account archive / peer devices -------------------------------------

  /// Current durable account-MAM catch-up cursor. The cursor is only written
  /// by a completed archive query (`saveCursor`), so a change across a
  /// reconnect is evidence that the query ran; it is not evidence that any
  /// particular archived message decrypted.
  Future<({String? id, String? ts})> accountMamCursor(LiveClient client) async {
    final cursor = await client.db.messagesDao.archiveCursor();
    return (id: cursor.afterId, ts: cursor.start?.toIso8601String());
  }

  /// Device ids another account currently publishes for [peer] on the legacy
  /// and post-quantum PEP nodes, as read by [observer]. Used to prove a second
  /// device installation was announced before messages were encrypted.
  Future<({Set<int> omemo, Set<int> pq})> peerDeviceIds(
    LiveClient observer,
    LiveClient peer,
  ) async {
    final pubsub = observer.session.xmpp.omemoPubSub;
    if (pubsub == null) {
      return (omemo: const <int>{}, pq: const <int>{});
    }
    final classic = await pubsub.resolveOmemoDevices(JID.fromString(peer.jid));
    final postQuantum = await pubsub.fetchPqDeviceIds(JID.fromString(peer.jid));
    return (omemo: classic.devices, pq: postQuantum.devices);
  }

  // --- direct messages -----------------------------------------------------

  ChatTrackConfirm get _confirm => ChatTrackConfirm(
    confirmPlaintext:
        ({required String contact, required Track alternative}) async {
          // ignore: avoid_print
          print('[xmpp-live] plaintext send confirmed for $contact');
          return true;
        },
    reviewTrust: (SendReview review) async {
      // ignore: avoid_print
      print(
        '[xmpp-live] trust review approved: track=${review.track.stored} '
        'members=${review.members.length} added=${review.added.length} '
        'keyless=${review.keyless.length}',
      );
      return true;
    },
  );

  /// Establishes a mutual roster subscription and waits for presence both
  /// ways. This is the online trust step before any offline window.
  Future<void> establishMutualTrust(LiveClient a, LiveClient b) async {
    await a.session.messages.syncChat(b.jid);
    await b.session.messages.syncChat(a.jid);
    final rosterA = a.session.xmpp.connection!.getManagerById<RosterManager>(
      rosterManager,
    )!;
    final rosterB = b.session.xmpp.connection!.getManagerById<RosterManager>(
      rosterManager,
    )!;
    if (await a.db.contactsDao.rosterEntry(b.jid) == null) {
      await rosterA.addToRoster(b.jid, b.account);
    }
    if (await b.db.contactsDao.rosterEntry(a.jid) == null) {
      await rosterB.addToRoster(a.jid, a.account);
    }
    await a.session.xmpp.requestSubscription(JID.fromString(b.jid));
    await b.session.xmpp.requestSubscription(JID.fromString(a.jid));
    await a.session.xmpp.subscribePeerPep(JID.fromString(b.jid));
    await b.session.xmpp.subscribePeerPep(JID.fromString(a.jid));

    await waitForCheck(
      'mutual roster subscription between ${a.label} and ${b.label}',
      () async {
        for (final client in [a, b]) {
          for (final pending
              in client.session.xmpp.pendingIncomingRequests.toList()) {
            await client.session.xmpp.acceptSubscription(
              JID.fromString(pending),
            );
          }
        }
        final aSub = (await a.db.contactsDao.rosterEntry(b.jid))?.subscription;
        final bSub = (await b.db.contactsDao.rosterEntry(a.jid))?.subscription;
        return aSub == 'both' && bSub == 'both';
      },
      diagnose: () async =>
          '${a.label}->${b.label}=${(await a.db.contactsDao.rosterEntry(b.jid))?.subscription} '
          '${b.label}->${a.label}=${(await b.db.contactsDao.rosterEntry(a.jid))?.subscription} '
          'pendingA=${a.session.xmpp.pendingIncomingRequests} '
          'pendingB=${b.session.xmpp.pendingIncomingRequests}',
    );

    await a.session.xmpp.sendAvailablePresence();
    await b.session.xmpp.sendAvailablePresence();
    await waitForCheck(
      'both ends see each other online',
      () async =>
          a.session.xmpp.presence.of(b.jid) != null &&
          b.session.xmpp.presence.of(a.jid) != null,
      diagnose: () async =>
          '${a.label} sees ${b.label}='
          '${a.session.xmpp.presence.of(b.jid) != null}, '
          '${b.label} sees ${a.label}='
          '${b.session.xmpp.presence.of(a.jid) != null}',
    );
  }

  /// Waits until both sides can resolve usable recipients on both encrypted
  /// tracks. This is a real send preparation with blind-trust policy applied.
  Future<void> waitForEncryptionReady(LiveClient a, LiveClient b) async {
    await waitForCheck(
      'OMEMO and PQ keys/trust resolve in both directions',
      () async {
        for (final sender in [a, b]) {
          final target = sender == a ? b : a;
          for (final track in [Track.omemo, Track.pqOmemo]) {
            final recipients = await sender.session.xmpp.prepareEncryptedSend(
              target.jid,
              track,
              group: false,
            );
            if (recipients == null || recipients.isEmpty) return false;
          }
        }
        return true;
      },
      diagnose: () async {
        final parts = <String>[];
        for (final sender in [a, b]) {
          final target = sender == a ? b : a;
          for (final track in [Track.omemo, Track.pqOmemo]) {
            try {
              final recipients = await sender.session.xmpp.prepareEncryptedSend(
                target.jid,
                track,
                group: false,
              );
              parts.add(
                '${sender.account}->${target.account} ${track.stored}='
                '${recipients?.length ?? -1}',
              );
            } catch (error) {
              parts.add(
                '${sender.account}->${target.account} ${track.stored}=err:$error',
              );
            }
          }
        }
        return parts.join('; ');
      },
    );
  }

  Future<ChatSendResult> sendDirect(
    LiveClient from,
    LiveClient to,
    String body,
    Track track, {
    required String label,
  }) async {
    await from.session.messages.syncChat(to.jid);
    final result = await from.session
        .transport(
          to.jid,
          XmppSendOptions(pinnedTrack: track, confirm: _confirm),
        )
        .sendText(body, l10n: l10n, onQueued: () {});
    final ok = result.sent && result.queued;
    check(
      '$label accepted by ${from.label} on ${track.stored}',
      ok,
      ok
          ? 'queued and sent'
          : 'sent=${result.sent} queued=${result.queued} '
                'failure=${result.failureReason}',
    );
    if (!ok) throw LiveAbort('$label accepted');
    return result;
  }

  // --- group rooms ---------------------------------------------------------

  Future<String> createPrivateRoom({
    required LiveClient owner,
    required List<LiveClient> members,
    required String title,
  }) async {
    final invitees = [
      for (final member in members)
        if (member != owner) member.jid,
    ];
    final result = await owner.session.rooms.createGroup(title, invitees);
    var detail = 'error=${result.error}';
    if (result.inviteFailure != null) {
      detail = '$detail inviteFailure=${result.inviteFailure!.reason}';
    }
    check(
      'room created by ${owner.account}',
      result.ok,
      result.ok ? 'title=$title' : detail,
    );
    if (!result.ok || result.roomJid == null) {
      throw LiveAbort('room created');
    }
    final room = result.roomJid!;
    check(
      'room is the dedicated private non-anonymous room',
      result.privateNonAnonymous &&
          room.endsWith('@conference.${config.domain}'),
      'room=$room privateNonAnonymous=${result.privateNonAnonymous}',
    );
    check(
      'every room invitation was accepted by the service',
      result.inviteFailure == null,
      '${result.inviteFailure?.reason ?? 'none'}$detail',
    );
    for (final member in members) {
      if (member == owner) continue;
      final existing = await member.db.conversationsDao.getChat(room);
      check(
        '${member.account} had no record of $room before the invite',
        existing == null,
      );
    }
    return room;
  }

  Future<void> acceptRoomInvite(
    LiveClient client,
    String room,
    String nick,
  ) async {
    GroupInvitation? find(List<GroupInvitation> invitations) {
      for (final invitation in invitations) {
        if (invitation.roomId == room) return invitation;
      }
      return null;
    }

    await waitForCheck(
      '${client.label} received the invitation to $room',
      () async =>
          find(await client.session.contacts.watchInvitations().first) != null,
      diagnose: () async => 'no invitation in the local store',
    );
    final invitation = find(
      await client.session.contacts.watchInvitations().first,
    )!;
    final result = await client.session.contacts.acceptInvite(
      invitation,
      nick: nick,
    );
    check(
      '${client.label} accepted the invitation and joined as $nick',
      result.chatKey != null,
      '${result.reason ?? ''}',
    );
    if (result.chatKey == null) {
      throw LiveAbort('${client.label} accepted invitation');
    }
  }

  /// Waits for a client's live room state to contain exactly [onlineCount]
  /// present occupants, with every [presentNicks] entry having a real JID and
  /// no [absentNicks] entry present.
  Future<void> waitForRoomMembers(
    LiveClient client,
    String room, {
    required int onlineCount,
    required Set<String> presentNicks,
    Set<String> absentNicks = const {},
  }) async {
    await waitForCheck(
      '${client.label} sees $onlineCount online occupant(s) in the room',
      () async {
        final state = await client.session.xmpp.groupChatState(room);
        if (state == null || !state.joined) return false;
        final present = state.members.values.where(_memberPresent).toList();
        if (present.length != onlineCount) return false;
        for (final nick in presentNicks) {
          final member = state.members[nick];
          if (member == null ||
              !_memberPresent(member) ||
              member.realJid == null) {
            return false;
          }
        }
        for (final nick in absentNicks) {
          final member = state.members[nick];
          if (member != null && _memberPresent(member)) return false;
        }
        return true;
      },
      diagnose: () async {
        final state = await client.session.xmpp.groupChatState(room);
        final present = state == null
            ? <String>[]
            : [
                for (final entry in state.members.entries)
                  if (_memberPresent(entry.value))
                    '${entry.key}${entry.value.realJid == null ? '?' : ''}',
              ];
        return 'joined=${state?.joined} present=${present.length} $present';
      },
    );
  }

  Future<void> sendGroup(
    LiveClient from,
    String room,
    String body, {
    required String label,
    RoomRecipient? recipient,
    ChatReplyTarget? reply,
  }) async {
    final chat = await from.db.conversationsDao.getChat(room);
    if (chat == null || !chat.isGroup) {
      fail('$label: room conversation exists on ${from.label}', 'missing');
      throw LiveAbort('$label room conversation');
    }
    final options = XmppSendOptions(
      isGroup: true,
      mucEncryptable: chat.mucPrivateNonAnonymous,
      pinnedTrack: Track.none,
      privateRecipient: recipient,
      confirm: _confirm,
    );
    final result = await from.session
        .transport(room, options)
        .sendText(body, l10n: l10n, onQueued: () {}, reply: reply);
    final ok = result.sent && result.queued;
    check(
      '$label accepted by ${from.label}'
      '${recipient == null ? '' : ' for ${recipient.nick}'}',
      ok,
      ok
          ? 'queued and sent'
          : 'sent=${result.sent} queued=${result.queued} '
                'failure=${result.failureReason}',
    );
    if (!ok) throw LiveAbort('$label accepted');
  }

  Future<RoomRecipient> resolvePrivateRecipient(
    LiveClient client,
    String room,
    String nick,
  ) async {
    await waitForCheck(
      '${client.label} can resolve private recipient $nick',
      () async =>
          await client.session.xmpp.membership.privateRecipient(room, nick) !=
          null,
      diagnose: () async {
        final state = await client.session.xmpp.groupChatState(room);
        final member = state?.members[nick];
        return 'joined=${state?.joined} member=${member?.nick} '
            'role=${member?.role.value} realJid=${member?.realJid != null}';
      },
    );
    final recipient = await client.session.xmpp.membership.privateRecipient(
      room,
      nick,
    );
    return recipient!;
  }

  /// Cleans up only the room this run created and the bookmarks that point
  /// at it. Existing server resources and accounts are never touched.
  Future<void> cleanupRoom({
    required LiveClient owner,
    required String room,
    required List<LiveClient> members,
  }) async {
    final issues = <String>[];
    final connected = [
      for (final member in members)
        if (member.session.xmpp.state == ConnectionStatus.connected) member,
    ];
    for (final member in connected.where((member) => member != owner)) {
      try {
        await member.session.xmpp.leaveGroupChat(room);
      } catch (error) {
        issues.add('${member.label} leave: $error');
      }
      try {
        final retracted = await member.session.xmpp.retractConferenceBookmark(
          room,
        );
        if (!retracted) issues.add('${member.label} bookmark retract');
      } catch (error) {
        issues.add('${member.label} bookmark: $error');
      }
      try {
        await member.db.conversationsDao.clearRoomNick(room);
      } catch (error) {
        issues.add('${member.label} clear nick: $error');
      }
    }
    final leaveDeadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(leaveDeadline)) {
      final state = await owner.session.xmpp.groupChatState(room);
      final others = state == null
          ? 0
          : state.members.values
                .where(
                  (member) =>
                      _memberPresent(member) && member.nick != owner.nick,
                )
                .length;
      if (others == 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (connected.contains(owner)) {
      try {
        final result = await owner.session.rooms.destroy(room);
        if (result == DestroyRoomResult.failed) {
          issues.add('owner destroy refused');
        } else if (result == DestroyRoomResult.syncFailed) {
          issues.add('owner bookmark retract failed');
        }
      } catch (error) {
        issues.add('owner destroy: $error');
        try {
          await owner.session.xmpp.leaveGroupChat(room);
          await owner.session.xmpp.retractConferenceBookmark(room);
          await owner.db.conversationsDao.clearRoomNick(room);
        } catch (_) {
          // Best effort after a failed destroy.
        }
      }
    } else {
      issues.add('owner was not connected; room cleanup incomplete');
    }
    check(
      'cleanup: only the test-created room and its bookmarks were removed',
      issues.isEmpty,
      issues.isEmpty ? 'room=$room' : issues.join('; '),
    );
  }

  // --- teardown ------------------------------------------------------------

  Future<void> dispose() async {
    final issues = <String>[];
    for (final client in _clients.values) {
      try {
        await client.session.dispose();
      } catch (error) {
        issues.add('${client.label} session: $error');
      }
      try {
        await client.cancelInbound();
      } catch (error) {
        issues.add('${client.label} listener: $error');
      }
      try {
        await client.db.close();
      } catch (error) {
        issues.add('${client.label} database: $error');
      }
    }
    try {
      protocol.dispose();
    } catch (error) {
      issues.add('protocol: $error');
    }
    try {
      await closeGlobalDatabase();
    } catch (error) {
      issues.add('prefs: $error');
    }
    try {
      await persistSecureStorage();
    } catch (error) {
      issues.add('test keystore state: $error');
    }
    check(
      'cleanup: sessions, databases and test state closed',
      issues.isEmpty,
      issues.isEmpty ? '${_clients.length} client(s)' : issues.join('; '),
    );
  }
}

Future<void> _writeSecureFile(File file) async {
  final all = await const FlutterSecureStorage().readAll();
  await file.parent.create(recursive: true);
  await file.writeAsString(jsonEncode(all), flush: true);
  await _restrict(file.path, '600');
}

Future<void> _restrict(String path, String mode) async {
  try {
    await Process.run('chmod', [mode, path]);
  } catch (_) {
    // Best effort on platforms without chmod; the directory is still private
    // to the invoking user in the normal test environment.
  }
}
