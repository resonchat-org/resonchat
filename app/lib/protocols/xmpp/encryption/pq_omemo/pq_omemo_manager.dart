// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Owns the local PQ OMEMO device on top of omemo_pq and
// wires it into the message path: publish our bundle, build sessions, encrypt
// on PQ OMEMO when the chat qualifies, and decrypt inbound PQ messages.
//
// OMEMO keeps going through moxxmpp untouched, so standard clients
// stay interoperable.

import 'dart:async';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart';
import 'package:synchronized/synchronized.dart';
import 'package:xml/xml.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/bounded.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_list_snapshot.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

/// Why a PQ send cannot proceed.
enum PqBlockReason {
  notReady,
  invalidTarget,
  deviceListUnreadable,
  noAnnouncedDevices,

  /// An active device of a recipient is UNDECIDED: the user has to decide
  /// first (monocles TrustKeysActivity).
  undecidedDevice,

  /// A recipient has no trusted and active device with a session.
  noTrustedDevice,
}

/// Outcome of [PqOmemoManager.encrypt].
class PqSendResult {
  const PqSendResult.sent(Omemo2EncryptedMessage this.message)
    : blockedReason = null,
      blockedJid = null,
      blockedDeviceId = null;

  const PqSendResult.blocked(
    PqBlockReason this.blockedReason, {
    this.blockedJid,
    this.blockedDeviceId,
  }) : message = null;

  final Omemo2EncryptedMessage? message;
  final PqBlockReason? blockedReason;
  final String? blockedJid;
  final int? blockedDeviceId;
}

/// Sends an OMEMO2 key-transport stanza (empty SCE envelope) to [bareJid]
/// (monocles `generateOmemo2KeyTransportMessage`).
typedef PqKeyTransportSender = Future<void> Function(
  String bareJid,
  Omemo2EncryptedMessage message,
);

/// Coordinates PQ-OMEMO device discovery, session setup and trust for one XMPP
/// account.
class PqOmemoManager {
  PqOmemoManager({
    required OmemoPubSub? Function() omemoPubSub,
    required this.store,
  }) : _resolvePublisher = omemoPubSub;

  final Logger _log = Logger('PqOmemoManager');
  final OmemoPubSub? Function() _resolvePublisher;
  OmemoPubSub get _publisher =>
      _resolvePublisher() ?? (throw StateError('OMEMO PubSub unavailable'));

  final AppOmemo2Store store;

  /// Set by the connection: sends heal / completion / heartbeat stanzas.
  PqKeyTransportSender? sendKeyTransport;

  /// monocles `trustedOrPreviouslyResponded(jid)`: roster contact, ourselves,
  /// or a chat we have sent to. Gates session completion and healing.
  Future<bool> Function(String bareJid)? trustedOrPreviouslyResponded;

  Omemo2Manager? _manager;
  final _deviceLock = Lock();
  CapabilityService? _capabilities;

  KeyIssue? failureFor(String owner, int id) =>
      _publisher.failures.get(Track.pqOmemo, owner, id);

  /// `healingAttempts`: at most one heal per device per run.
  final Set<(String, int)> _healingAttempts = {};

  bool get ready => _manager != null;

  Omemo2Manager? get manager => _manager;
  int? get deviceId => _manager?.deviceId;

  /// Classical identity key (33 bytes, `05` ‖ X25519).
  Uint8List? get identityKey => _manager?.identityKey;

  /// Classical fingerprint (trust key, hex of [identityKey]).
  String? get fingerprint => _manager?.fingerprint;

  DevicesDao get pqPins => store.pins;

  /// The single device-list owner is wired after the XmppService exists.
  void attachCapabilities(CapabilityService capabilities) {
    _capabilities = capabilities;
  }

  /// PEP told us [jid] changed its device list or bundles: retry devices whose
  /// fetch failed (monocles `clearErrorsInFetchStatusMap`).
  void invalidatePeer(JID jid) {
    final bare = omemo2BareJid(jid.toBare().toString());
    _publisher.failures.clear(bare, track: Track.pqOmemo);
  }

  Future<PqDeviceListSnapshot> _snapshotFor(String jid) {
    final capabilities = _capabilities;
    if (capabilities == null) {
      throw StateError('CapabilityService is not attached to PqOmemoManager');
    }
    return capabilities.pqSnapshotFor(JID.fromString(jid));
  }

  // ------------------------------------------------------------ lifecycle

  /// Offline delivery may precede bootstrap. Share one local manager (and its
  /// session lock) without waiting for or starting a network publication.
  Future<Omemo2Manager?> _openDevice(
    String bareJid, {
    int? classicDeviceId,
    bool regenerate = false,
    bool restoreOnly = false,
  }) => _deviceLock.synchronized(() async {
    final current = _manager;
    if (!regenerate && current != null) {
      if (omemo2SameBareJid(current.jid, bareJid)) return current;
      if (restoreOnly) return null;
    }
    if (restoreOnly) {
      // An incoming stanza cannot create or replace an account identity.
      final saved = await store.load(Omemo2StoreKey.device);
      if (saved == null || !omemo2SameBareJid(saved.jid, bareJid)) return null;
    }
    return _manager = await Omemo2Manager.open(
      store,
      jid: bareJid,
      deviceId: classicDeviceId,
      regenerate: regenerate,
    );
  });

  /// Opens (or creates) the local PQ OMEMO device and publishes it.
  ///
  /// [classicDeviceId] is reused as the OMEMO2 device id for a new device
  /// (monocles `getOwnDeviceId()` on both stacks); keys stay independent.
  Future<bool> initialise(
    String bareJid, {
    int? classicDeviceId,
    bool forceNew = false,
  }) => _start(bareJid, classicDeviceId, forcePublish: forceNew);

  Future<bool> _start(
    String bareJid,
    int? classicDeviceId, {
    bool regenerate = false,
    bool forcePublish = false,
  }) async {
    if (_resolvePublisher() == null) {
      _log.warning('no PubSub manager; PQ OMEMO unavailable');
      return false;
    }
    try {
      await _openDevice(
        bareJid,
        classicDeviceId: classicDeviceId,
        regenerate: regenerate,
      );
    } on Omemo2DeviceOwnerMismatch {
      _log.warning('OMEMO2 device belongs to another JID; regenerating');
      return _start(
        bareJid,
        classicDeviceId,
        regenerate: true,
        forcePublish: forcePublish,
      );
    } catch (e, st) {
      _log.severe('OMEMO2 device unavailable: $e', e, st);
      return false;
    }
    if (regenerate) {
      _publisher.failures.clearAll();
      _healingAttempts.clear();
    }
    final published = await publish(force: forcePublish);
    _log.info(
      published
          ? 'PQ bundle publish-if-needed done'
          : 'PQ bundle publish failed',
    );
    return published;
  }

  /// Drop the local OMEMO2 identity and mint a new one (monocles OMEMO2
  /// regenerate).
  Future<bool> regenerate({
    required String bareJid,
    int? classicDeviceId,
    bool wipeOther = false,
  }) async {
    final ok = await _start(
      bareJid,
      classicDeviceId,
      regenerate: true,
      forcePublish: true,
    );
    if (ok && wipeOther) await wipeOtherDevices();
    return ok;
  }

  /// Wipe other devices from the PQ OMEMO PEP list only.
  Future<bool> wipeOtherDevices() async {
    final manager = _manager;
    if (manager == null) return false;
    final bare = JID.fromString(manager.jid);
    final id = manager.deviceId;
    final ok = await _publisher.publishPqDeviceIds(bare, {id});
    if (ok) await _publisher.replacePublishedPqDevices({id});
    return ok;
  }

  /// monocles `publishBundlesIfNeeded` on the OMEMO2 nodes: reconcile the
  /// server copy of our bundle, republish when it is stale, then make sure
  /// our device id is announced.
  Future<bool> publish({bool force = false}) async {
    final manager = _manager;
    if (manager == null) return false;
    final bare = JID.fromString(manager.jid);
    final fetched = await _publisher.fetchPqBundle(bare, manager.deviceId);
    if (!fetched.reachable && !force) {
      // `pepBroken`: never overwrite what we could not read.
      _log.warning('own OMEMO2 bundle unreadable; not republishing');
      return false;
    }
    final next = await manager.bundleToPublish(fetched.bundle, force: force);
    if (next != null) {
      final ok = await _publisher.publishPqBundle(bare, manager.deviceId, next);
      if (!ok) return false;
    }
    final announced = await _publisher.publishOwnPqDeviceIdIfNeeded(
      bare,
      manager.deviceId,
    );
    return announced;
  }

  // --------------------------------------------------------------- sessions

  /// Preload usable sessions. An explicit send may retry a transient PEP
  /// failure even if no device-list notification arrived in the meantime.
  Future<bool> prepareDevices(String owner, Set<int> ids) async {
    if (_manager == null) return false;
    return _syncDevices({owner: ids});
  }

  /// Share one bundle budget across the entire message, including our other
  /// devices. A room with one device per member can still fetch in parallel.
  Future<bool> _syncDevices(Map<String, Set<int>> announced) async {
    final manager = _manager!;
    final pending = <(String, int)>[];
    var complete = true;
    for (final MapEntry(key: owner, value: ids) in announced.entries) {
      final update = await manager.registerDevices(owner, ids);
      if (update.ownDeviceMissing) {
        unawaited(
          _publisher.publishOwnPqDeviceIdIfNeeded(
            JID.fromString(manager.jid),
            manager.deviceId,
          ),
        );
      }
      for (final rid in update.devicesNeedingSession) {
        if (failureFor(owner, rid) != null) {
          complete = false;
        } else {
          pending.add((owner, rid));
        }
      }
    }
    var loaded = 0;
    await forEachBounded(pending, kBundleFetchConcurrency, (device) async {
      if (await _buildSessionFromPep(device.$1, device.$2)) loaded++;
    });
    return complete && loaded == pending.length;
  }

  /// `buildSessionFromOmemo2PEP`. False when no session could be built.
  Future<bool> _buildSessionFromPep(
    String owner,
    int rid, {
    bool replace = false,
  }) async {
    final manager = _manager;
    if (manager == null) return false;
    final publisher = _publisher;
    final started = publisher.failures.generation(owner);
    final bundle = await publisher.getPqBundle(JID.fromString(owner), rid);
    if (publisher != _resolvePublisher() ||
        manager != _manager ||
        publisher.failures.generation(owner) != started) {
      return false;
    }
    if (bundle == null || bundle.pqIdentity == null) return false;
    try {
      await manager.buildSession(owner, rid, bundle, ifNeeded: !replace);
      return true;
    } on Omemo2CryptoException catch (e) {
      final changed = e is Omemo2PqIdentityChangedException;
      final authenticated = await bundle.verifyPqIdentity();
      if (changed &&
          authenticated &&
          publisher == _resolvePublisher() &&
          publisher.failures.generation(owner) == started) {
        await store.trust.requireVerification(
          e.jid,
          e.classicalFingerprint,
          e.classicalFingerprint,
        );
      }
      publisher.failures.record(
        Track.pqOmemo,
        owner,
        rid,
        changed || !authenticated || e is Omemo2HandshakeAuthenticationException
            ? KeyIssue.security
            : KeyIssue.temporary,
        e.runtimeType,
        started: started,
      );
    }
    return false;
  }

  /// Classical fingerprint of (owner, rid), building the session from PEP if
  /// there is none yet. Null when the device has no usable bundle.
  Future<String?> peerFingerprint(String owner, int rid) async {
    final manager = _manager;
    if (manager == null) return null;
    final name = omemo2BareJid(owner);
    if (name == manager.jid && rid == manager.deviceId) {
      return manager.fingerprint;
    }
    final existing = await manager.sessionFingerprint(name, rid);
    if (existing != null) return existing;
    if (failureFor(name, rid) != null) return null;
    if (!await _buildSessionFromPep(name, rid)) return null;
    return manager.sessionFingerprint(name, rid);
  }

  /// Applies [owner]'s announced device list to session trust (active flags).
  Future<void> registerDevices(String owner, Set<int> ids) async {
    final manager = _manager;
    if (manager == null) return;
    final update = await manager.registerDevices(owner, ids);
    if (update.ownDeviceMissing) {
      await _publisher.publishOwnPqDeviceIdIfNeeded(
        JID.fromString(manager.jid),
        manager.deviceId,
      );
    }
  }

  // --------------------------------------------------------------- encrypt

  /// monocles `encryptOmemo2` for one message.
  ///
  /// [recipients] are the contact or the MUC members' real JIDs; our own
  /// other devices always get a key. [to] is the SCE `<to>` (the room in a
  /// MUC, otherwise the contact). Sessions are created for announced devices
  /// first; an active undecided device blocks the send until the user
  /// decides, untrusted ones are left out.
  Future<PqSendResult> encrypt({
    required List<String> recipients,
    required String to,
    String? body,
    List<XmlElement> extraContent = const [],
    bool acceptEmpty = false,
    Map<String, Set<int>>? reviewed,
  }) async {
    final manager = _manager;
    if (manager == null) {
      return const PqSendResult.blocked(PqBlockReason.notReady);
    }
    final own = manager.jid;
    final peers = <String>{};
    try {
      for (final raw in recipients) {
        final bare = omemo2BareJid(JID.fromString(raw).toBare().toString());
        if (bare != own) peers.add(bare);
      }
    } catch (_) {
      return const PqSendResult.blocked(PqBlockReason.invalidTarget);
    }
    if (peers.isEmpty && !acceptEmpty) {
      return const PqSendResult.blocked(PqBlockReason.invalidTarget);
    }

    final announced = <String, Set<int>>{};
    if (reviewed != null) {
      for (final jid in [...peers, own]) {
        announced[jid] = reviewed[jid] ?? {};
      }
    } else {
      for (final jid in [...peers, own]) {
        final PqDeviceListSnapshot snapshot;
        try {
          snapshot = await _snapshotFor(jid);
        } catch (e) {
          _log.warning('PQ device list for $jid failed: $e');
          if (jid == own) continue;
          return PqSendResult.blocked(
            PqBlockReason.deviceListUnreadable,
            blockedJid: jid,
          );
        }
        if (!snapshot.reliable) {
          if (jid == own) continue;
          return PqSendResult.blocked(
            PqBlockReason.deviceListUnreadable,
            blockedJid: jid,
          );
        }
        if (jid != own && snapshot.devices.isEmpty) {
          return PqSendResult.blocked(
            PqBlockReason.noAnnouncedDevices,
            blockedJid: jid,
          );
        }
        announced[jid] = snapshot.devices;
      }
      if (!await _syncDevices(announced)) {
        return const PqSendResult.blocked(PqBlockReason.deviceListUnreadable);
      }
    }
    for (final entry in announced.entries) {
      var hasTrustedDevice = false;
      for (final rid in entry.value) {
        if (entry.key == own && rid == manager.deviceId) continue;
        if (!await manager.hasSession(entry.key, rid)) continue;
        final status = await manager.sessionTrust(entry.key, rid);
        if (status.isTrustedAndActive) hasTrustedDevice = true;
        if (status.active && status.trust == Omemo2Trust.undecided) {
          return PqSendResult.blocked(
            PqBlockReason.undecidedDevice,
            blockedJid: entry.key,
            blockedDeviceId: rid,
          );
        }
      }
      // A successfully prepared member must not mask another member whose
      // entire device list was unusable. Our other devices remain optional.
      if (!hasTrustedDevice && entry.key != own && !acceptEmpty) {
        return PqSendResult.blocked(
          PqBlockReason.noTrustedDevice,
          blockedJid: entry.key,
        );
      }
    }

    try {
      final message = await manager.encrypt(
        recipients: peers,
        to: omemo2BareJid(to),
        body: body,
        extraContent: extraContent,
        acceptEmpty: acceptEmpty,
        devices: reviewed == null ? null : announced,
      );
      return PqSendResult.sent(message);
    } on Omemo2NoRecipientException catch (e) {
      _log.warning('PQ send refused: ${e.message}');
      return const PqSendResult.blocked(PqBlockReason.noTrustedDevice);
    }
  }

  // --------------------------------------------------------------- decrypt

  /// monocles `processReceivingOmemo2PayloadMessage` plus its side effects
  /// (bundle republish, session completion, heartbeat, healing, pin fill).
  ///
  /// [live] is false for archive / history copies: a broken session found
  /// there is not healed (it is most likely a duplicate). A live failure can
  /// trigger healing for a known sender or in a [privateNonAnonymousRoom].
  Future<Omemo2DecryptResult> decrypt(
    Omemo2EncryptedMessage message, {
    required String ownBareJid,
    required String from,
    required String? expectedTo,
    DateTime? stanzaTimestamp,
    bool live = true,
    bool privateNonAnonymousRoom = false,
  }) async {
    final manager = await _openDevice(ownBareJid, restoreOnly: true);
    if (manager == null) {
      throw const Omemo2NotEncryptedForThisDeviceException();
    }
    final Omemo2DecryptResult result;
    try {
      result = await manager.decryptMessage(
        message,
        from: from,
        expectedTo: expectedTo,
        stanzaTimestamp: stanzaTimestamp,
      );
    } on Omemo2BrokenSessionException catch (e) {
      if (live) {
        unawaited(
          _heal(
            e.jid,
            e.deviceId,
            privateNonAnonymousRoom: privateNonAnonymousRoom,
          ),
        );
      }
      rethrow;
    } on Omemo2PqIdentityChangedException catch (e) {
      await store.trust.requireVerification(
        e.jid,
        e.classicalFingerprint,
        e.classicalFingerprint,
      );
      _log.severe('OMEMO2 PQ identity changed: $e');
      rethrow;
    }
    // Until this stream has a publisher, there is no route for key transports
    // or bundle IQs. Bootstrap will reconcile any consumed prekeys.
    if (_resolvePublisher() != null) unawaited(_afterDecrypt(result));
    return result;
  }

  Future<void> _afterDecrypt(Omemo2DecryptResult result) async {
    try {
      final sender = result.senderJid;
      final sid = result.senderDeviceId;
      if (result.preKeyMessage) {
        // `postPreKeyMessageHandling`.
        if (result.republishBundle) await publish();
        if (await _mayRespond(sender)) {
          await _sendKeyTransport(sender, sid);
        }
      }
      if (result.heartbeatDue) await _sendKeyTransport(sender, sid);
      if (result.pqPinMissing) {
        // `reconcileOmemo2PqPinIfMissing`.
        final bundle = await _publisher.getPqBundle(
          JID.fromString(sender),
          sid,
        );
        if (bundle != null) {
          final r = await _manager?.reconcilePqPin(sender, sid, bundle);
          _log.fine('PQ pin reconciliation for $sender/$sid: ${r?.name}');
        }
      }
    } catch (e) {
      _log.warning('OMEMO2 post-decrypt handling failed: $e');
    }
  }

  Future<bool> _mayRespond(String jid) async =>
      await trustedOrPreviouslyResponded?.call(jid) ?? false;

  /// `notifyRequiresHealing`: rebuild from PEP, then complete the session.
  Future<void> _heal(
    String jid,
    int rid, {
    required bool privateNonAnonymousRoom,
  }) async {
    try {
      if (!privateNonAnonymousRoom && !await _mayRespond(jid)) return;
      if (!_healingAttempts.add((jid, rid))) return;
      _log.info('attempting to heal OMEMO2 session with $jid/$rid');
      if (await _buildSessionFromPep(jid, rid, replace: true)) {
        await _sendKeyTransport(jid, rid);
      }
    } catch (e) {
      _log.warning('OMEMO2 heal for $jid/$rid failed: $e');
    }
  }

  /// `completeOmemo2Session`.
  Future<void> _sendKeyTransport(String jid, int rid) async {
    final sender = sendKeyTransport;
    final manager = _manager;
    if (sender == null || manager == null) return;
    final message = await manager.encryptKeyTransport(jid, rid);
    if (message == null) return;
    await sender(jid, message);
  }

  // ------------------------------------------------------------ fingerprints

  /// Hybrid fingerprint of our own OMEMO2 identity (monocles
  /// `getOwnHybridFingerprint`).
  String? get hybridFingerprint => _manager?.hybridFingerprint;

  /// Hybrid fingerprint of a peer key, or null when no PQ identity is pinned.
  Future<String?> hybridFingerprintFor(String owner, String classical) async =>
      _manager?.hybridFingerprintFor(owner, classical);

  /// monocles `verifyFingerprints` for one scanned `omemo-pq` entry:
  /// [classical] is the 66-hex trust key. With a [hybrid] fingerprint the
  /// pinned PQ identity must match it, or the device's bundle must prove it
  /// (and is re-pinned); otherwise nothing is verified.
  Future<bool> verifyUriFingerprint({
    required String owner,
    required String classical,
    required int deviceId,
    String? hybrid,
  }) async {
    final manager = _manager;
    if (manager == null) return false;
    final name = omemo2BareJid(owner);
    final conflict = await store.trust.requiresVerification(name, classical);
    if (conflict && hybrid == null) return false;
    if (hybrid != null &&
        (conflict ||
            !await manager.verifyHybridFingerprint(name, classical, hybrid))) {
      final bundle = await _publisher.getPqBundle(
        JID.fromString(name),
        deviceId,
      );
      if (bundle == null ||
          !await manager.acceptHybridFingerprintFromBundle(
            name,
            classical,
            hybrid,
            bundle,
          )) {
        return false;
      }
    }
    final status = await store.getFingerprintStatus(name, classical);
    if (hybrid == null &&
        await store.trust.requiresVerification(name, classical)) {
      return false;
    }
    if (status == null) {
      // `preVerifyFingerprint`: verified, inactive, key not yet seen.
      await store.setFingerprintStatus(
        name,
        classical,
        const Omemo2FingerprintStatus(Omemo2Trust.verified, active: false),
      );
    } else if (!status.isVerified) {
      await store.setFingerprintStatus(name, classical, status.toVerified());
    }
    if (hybrid != null) {
      await store.trust.verifiedIdentity(name, classical);
      _resolvePublisher()?.failures.clear(name, track: Track.pqOmemo);
    }
    return true;
  }
}
