// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_dart/omemo_dart.dart' as axolotl;
import 'package:omemo_pq/omemo_pq.dart' as pqo;
import 'package:xml/xml.dart' show XmlDocument;

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/eme.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_service.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/negotiation.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/defacto.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_stanza.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';

/// Classic OMEMO manager that keeps XEP-0449 sticker metadata on the stanza.
///
/// XEP-0384 encrypts the message body only. Sticker metadata is content, and
/// on the PQ track it lives inside the encrypted SCE envelope; on the classic
/// track there is no envelope to carry it, so the marker and file-sharing
/// elements travel beside the encrypted fallback body where the receiving
/// client can still parse them. A plaintext DM sends them the same way.
///
/// Legacy retractions are the other exception: XEP-0424 metadata stays
/// outside while the encrypted fallback body authenticates the retraction.
bool omemoKeepsOutside(XMLNode element) {
  if (element.tag == 'sticker' &&
      element.attributes['xmlns'] == kStickersNamespace) {
    return true;
  }
  if (element.tag == 'file-sharing' &&
      element.attributes['xmlns'] == kSfsNamespace) {
    return true;
  }
  if (element.tag == 'retract' &&
      element.attributes['xmlns'] == messageRetractionXmlns) {
    return true;
  }
  return element.tag == 'fallback' &&
      element.attributes['xmlns'] == fallbackIndicationXmlns &&
      element.attributes['for'] == messageRetractionXmlns;
}

class _ResonOmemoManager extends OmemoManager {
  _ResonOmemoManager(super.getOmemoManager, super.shouldEncryptStanza);

  @override
  bool shouldEncryptElement(XMLNode element) {
    if (omemoKeepsOutside(element)) return false;
    return super.shouldEncryptElement(element);
  }
}

final _log = Logger('OmemoDevices');

/// Long-lived account identities and per-stream discovery and publication.
typedef PreparedDevices = ({Set<int> ids, KeyIssues issues});

mixin OmemoDevices {
  String? get myJid;
  XmppConnection? get connection;
  PubSubManager? get pubsub;
  OmemoDeviceStore? get deviceStore;
  PqOmemoManager? get pqOmemo;
  FingerprintTrustStore? get fingerprintTrust;
  Future<bool> trustedOrPreviouslyResponded(String bareJid);
  String allocateStanzaId();

  late final fingerprints = FingerprintService(
    fingerprintTrust: fingerprintTrust,
    pqOmemo: pqOmemo,
    myJid: () => myJid,
    classicDeviceId: () => _omemo?.getDeviceId(),
    omemoPubSub: () => omemoPubSub,
    capabilitiesFor: capabilitiesFor,
    invalidate: invalidateCapabilities,
  );

  axolotl.AxolotlOmemoManager? _omemo;

  /// In-flight device initialisation, shared by racing callers.
  Future<axolotl.AxolotlOmemoManager>? _omemoInit;
  OmemoManager? _moxxOmemo;
  OmemoManager? get moxxOmemo => _moxxOmemo;
  axolotl.AxolotlOmemoManager? get omemo => _omemo;

  /// Fires when a PEP node we care about changes, so cached capabilities
  /// can be dropped instead of waiting out the TTL.
  final _capabilityChanges = StreamController<JID>.broadcast();
  Stream<JID> get capabilityChanges => _capabilityChanges.stream;

  OmemoPubSub? _omemoPubSub;
  OmemoPubSub? get omemoPubSub => _omemoPubSub;

  /// Both protocols share a fresh capability cache for each stream.
  CapabilityService attachOmemoPubSub(OmemoPubSub publisher) {
    _lastDeviceLists.clear();
    _omemoPubSub = publisher;
    pqOmemo
      ?..sendKeyTransport = _sendPqKeyTransport
      ..trustedOrPreviouslyResponded = trustedOrPreviouslyResponded;
    final service = CapabilityService(
      omemoPubSub: () => publisher,
      ourDeviceId: () async => omemo?.getDeviceId(),
      ourPqDevices: () async {
        final pq = pqOmemo;
        final id = pq?.deviceId;
        return (pq?.ready ?? false) && id != null ? {id} : const <int>{};
      },
    );
    attachCapabilities(service);
    return service;
  }

  /// Attaches the capability resolver used for outgoing messages.
  void attachCapabilities(CapabilityService service) {
    _capabilities = service;
    // The PQ resolver must consume the same cache/refresh path; never let it
    // read the PQ OMEMO device list directly.
    pqOmemo?.attachCapabilities(service);
  }

  CapabilityService? _capabilities;

  OmemoManager bindOmemo(String bareJid) {
    return _moxxOmemo = _ResonOmemoManager(
      // Lazy: an OMEMO event can arrive before the device is created.
      () => _omemoOrCreate(bareJid),
      // Skip IQs to avoid recursive capability queries. Encrypting bodyless
      // notifications creates empty messages in Conversations. PQ messages
      // already carry ciphertext and must keep their fallback body in clear.
      (toJid, stanza) async =>
          stanza.tag == 'message' &&
          stanza.firstTag('body') != null &&
          stanza.firstTag('encrypted', xmlns: pqo.omemo2Xmlns) == null &&
          await _shouldEncrypt(toJid),
    );
  }

  void cancelDeviceLoads() {
    _deviceLoads.clear();
    // An early delivery on the next stream must not use the old publisher.
    _omemoPubSub = null;
  }

  Duration get deviceSnapshotLifetime => _capabilities?.ttl ?? Duration.zero;

  Object? deviceRevision(String bare) => _capabilities?.revision(bare);

  void invalidateCapabilities(JID jid) {
    final bare = jid.toBare().toString();
    _deviceLoads.removeWhere((key, _) => key.$1 == bare);
    _capabilities?.invalidate(jid);
  }

  /// A foreground send retry may replace transient key failures now. Confirmed
  /// missing, restricted and security outcomes keep their negative lifetime.
  void retryKeysForSend(String bare, Track track) =>
      _capabilities?.retryForSend(bare, track);

  Future<bool> _shouldEncrypt(JID to) async {
    final caps = await _capabilities?.forChat(to);
    if (caps == null || !caps.reliable) return false;
    return caps.mode != EncMode.none;
  }

  /// Capabilities for [to], or null when they could not be established.
  Future<ChatCapabilities?> capabilitiesFor(
    JID to, {
    Track? requiredTrack,
  }) async {
    final caps = _capabilities;
    if (caps == null) return null;
    try {
      return await caps.forChat(to, requiredTrack: requiredTrack);
    } catch (e) {
      // A capability lookup that throws is indistinguishable, for our
      // purposes, from one that found nothing. Letting it escape would take
      // the send button down with it.
      _log.warning('capability lookup for $to failed: $e');
      return null;
    }
  }

  /// A PQ send needs only the OMEMO2 list. The combined capability snapshot may
  /// still be probing classic bundles for every old device on the account.
  Future<TrackResolution> resolveDirectTrack(JID to, Track requested) async {
    if (requested == Track.pqOmemo) {
      try {
        final list = await _capabilities?.pqSnapshotFor(to);
        return resolvePqTrack(
          list != null && list.reliable ? list.devices : null,
        );
      } catch (e) {
        _log.warning('PQ device list lookup failed', e);
        return resolvePqTrack(null);
      }
    }
    return resolveTrack(
      requested: requested,
      capabilities: requested == Track.none
          ? null
          : await capabilitiesFor(to, requiredTrack: requested),
    );
  }

  // Reuse completed preparation only for the same live capability snapshot.
  // The weak key expires with the PEP cache. Trust is always read afresh.
  final _preparedIds = Expando<Set<int>>();
  final _deviceLoads = <(String, Track), Future<PreparedDevices>>{};

  Future<PreparedDevices> prepareDevicesForSend(String bare, Track track) {
    final key = (bare, track);
    return _deviceLoads.putIfAbsent(key, () {
      late final Future<PreparedDevices> task;
      task = _loadDevices(bare, track)
          .then((ids) {
            if (!identical(_deviceLoads[key], task)) {
              throw const SendKeysUnavailable();
            }
            return ids;
          })
          .whenComplete(() {
            if (identical(_deviceLoads[key], task)) _deviceLoads.remove(key);
          });
      return task;
    });
  }

  Future<PreparedDevices> _loadDevices(String bare, Track track) async {
    final jid = JID.fromString(bare);
    final pq = track == Track.pqOmemo;
    final issues = <KeyTarget, KeyIssue>{};
    PreparedDevices unavailable() => (
      ids: <int>{},
      issues: {
        (jid: bare, device: null):
            omemoPubSub?.failures.get(track, bare) ?? KeyIssue.temporary,
      },
    );
    final Set<int> ids;
    final Object source;
    ClassicDeviceList? classic;
    if (pq) {
      if (!pqOmemoReady) throw const SendKeysUnavailable();
      final snapshot = await _capabilities?.pqSnapshotFor(jid);
      if (snapshot == null || !snapshot.reliable) return unavailable();
      source = snapshot;
      ids = {...snapshot.devices};
    } else {
      final caps = await capabilitiesFor(jid, requiredTrack: track);
      classic = caps?.classicList;
      if (caps == null ||
          (!caps.classicReliable &&
              (classic == null || classic.failures.isEmpty))) {
        return unavailable();
      }
      source = caps;
      ids = {...caps.peerDevices};
      classic?.failures.forEach((id, reason) {
        issues[(jid: bare, device: id)] = reason;
      });
    }
    final prepared = _preparedIds[source];
    if (prepared != null) return (ids: prepared, issues: issues);
    if (pq) {
      if (!await pqOmemo!.prepareDevices(bare, ids)) {
        for (final id in ids) {
          final reason = pqOmemo!.failureFor(bare, id);
          if (reason != null) issues[(jid: bare, device: id)] = reason;
        }
        if (issues.isEmpty) throw const SendKeysUnavailable();
      }
      if (bare == myJid) ids.remove(pqOmemo!.deviceId);
    } else if (bare == myJid) {
      ids.remove(await _omemo?.getDeviceId());
    }
    await fingerprintTrust!.syncAnnouncedDevices(
      jid: bare,
      announcedIds: {...ids, ...?classic?.failures.keys},
      omemo2: pq,
    );
    if (!pq) {
      for (final id in ids) {
        if (await fingerprints.fingerprintFor(
              bare,
              id,
              omemo2: false,
              classic: classic,
            ) ==
            null) {
          issues[(jid: bare, device: id)] =
              omemoPubSub?.failures.get(track, bare, id) ?? KeyIssue.temporary;
        }
      }
    }
    ids.removeWhere((id) => issues.containsKey((jid: bare, device: id)));
    final result = Set<int>.unmodifiable(ids);
    if (issues.isEmpty) _preparedIds[source] = result;
    return (ids: result, issues: issues);
  }

  /// Returns our omemo_dart manager, creating and restoring the device on
  /// first use.
  ///
  /// This is called from moxxmpp's own event handler, so it *will* run
  /// before the app has finished starting: an OMEMO device-list push or a
  /// bundle fetch can arrive during connection setup, long before anything has
  /// called [ensureOmemoDevice]. Dereferencing a not-yet-created manager
  /// there crashed the connection outright, so the device is built lazily
  /// here instead.
  ///
  /// Restoring matters: a fresh device id on every start would keep
  /// appending to our own PEP device list and make peers encrypt to
  /// devices we no longer hold keys for.
  Future<axolotl.AxolotlOmemoManager> _omemoOrCreate(
    String bareJid, {
    int opkAmount = 20,
  }) async {
    // Several events can race here; building twice would orphan the first
    // device's keys, so the in-flight initialisation is shared.
    final manager =
        _omemo ??
        await (_omemoInit ??= _buildOmemo(
          bareJid,
          opkAmount: opkAmount,
        ).whenComplete(() => _omemoInit = null));
    if ((await manager.getDevice()).jid != bareJid) {
      throw StateError('OMEMO device account mismatch');
    }
    return manager;
  }

  Future<axolotl.AxolotlOmemoManager> _buildOmemo(
    String bareJid, {
    required int opkAmount,
  }) async {
    axolotl.AxolotlDevice device;
    final restored = await deviceStore?.load();
    if (restored != null) {
      if (restored.jid != bareJid) {
        throw StateError('Stored device account mismatch');
      }
      device = restored;
      _log.info('restored OMEMO device ${await device.deviceId}');
    } else {
      device = await axolotl.AxolotlDevice.generateNewDevice(
        bareJid,
        preKeyCount: opkAmount,
      );
      // Persist immediately (Conversations stores registration id / identity
      // keys at generation). Waiting for a successful PEP publish would
      // regenerate a new device on every failed announce.
      await deviceStore?.save(device);
      _log.info('generated new OMEMO device ${await device.deviceId}');
    }

    final manager = axolotl.AxolotlOmemoManager(
      device,
      fetchDeviceList: _fetchDeviceListDialectAware,
      fetchBundle: _fetchDeviceBundleDialectAware,
      commitDevice: (d) async {
        await deviceStore?.save(d);
      },
    );
    manager.trackPreKeyIds(device.store.preKeyStore.store.keys);
    _omemo = manager;
    return manager;
  }

  /// Recheck trust at the encryptor boundary without another PEP round trip.
  Future<List<int>?> _fetchDeviceListDialectAware(String jid) async {
    final bare = JID.fromString(jid).toBare().toString();
    final trust = fingerprintTrust;
    if (trust == null) return null;
    final ids = (await prepareDevicesForSend(bare, Track.omemo)).ids;
    final rows = await trust.identitiesFor(bare, omemo2: false);
    final active = rows.where((r) => r.active && ids.contains(r.deviceId));
    if (active.length != ids.length ||
        active.any(
          (r) => OmemoTrust.parse(r.trust) == FingerprintTrust.undecided,
        )) {
      throw const SendKeysUnavailable();
    }
    return [
      for (final r in active)
        if (OmemoTrust.parse(r.trust).allowsEncrypt) r.deviceId,
    ];
  }

  /// Bundle for one device across both OMEMO wire dialects.
  Future<axolotl.AxolotlBundle?> _fetchDeviceBundleDialectAware(
    String jid,
    int deviceId,
  ) async {
    final peer = JID.fromString(jid);
    final caps = await capabilitiesFor(peer, requiredTrack: Track.omemo);
    if (caps == null ||
        !caps.classicReliable ||
        !caps.peerDevices.contains(deviceId)) {
      return null;
    }
    final bundle =
        caps.classicList?.takeBundle(deviceId) ??
        await omemoPubSub
            ?.getOmemoBundle(peer, deviceId)
            .timeout(kDeviceListDeadline);
    final trust = fingerprintTrust;
    if (bundle == null || trust == null) return null;
    // A device id can be reused between review and session creation.
    await trust.rememberDevice(
      jid: jid,
      deviceId: deviceId,
      fingerprint: bundle.fingerprint,
      omemo2: false,
    );
    if (!await trust.mayEncryptToActive(jid, bundle.fingerprint)) return null;
    return bundle;
  }

  /// Creates (or restores) our OMEMO device and publishes its bundle if needed.
  ///
  /// Safe to call before the device exists — see [_omemoOrCreate] for why
  /// the creation cannot assume it is the first caller.
  ///
  /// Conversations `publishBundlesIfNeeded`: top up local OPKs, then reconcile
  /// against PEP and skip the write when the classic bundle is current.
  Future<int> ensureOmemoDevice({int opkAmount = 20}) async {
    final manager = await _omemoOrCreate(myJid!, opkAmount: opkAmount);
    final id = await manager.getDeviceId();
    final device = await manager.getDevice();
    final bare = connection!.connectionSettings.jid.toBare();

    // Local keys must outlive a flaky PEP publish (Conversations keeps the
    // registration id / identity pair in account DB independently of announce).
    await deviceStore?.save(device);

    // Replenish before reconcile so a drained pool forces a republish
    // (Conversations generates the shortfall inside publishBundlesIfNeeded).
    await replenishPrekeys(target: opkAmount);
    final bundle = await manager.getLocalBundle();

    // Classic stack only — never touches OMEMO2 / PQ nodes.
    final published = omemoPubSub == null
        ? await _moxxOmemo!
              .publishBundle(bundle)
              .then(
                // moxxmpp's payload bool is
                // `deviceBundlePublish.isType<PubSubError>()` — true means
                // failure.
                (r) => r.isType<bool>() && !r.get<bool>(),
                onError: (_) => false,
              )
        : await omemoPubSub!.publishOmemoBundleIfNeeded(
            bare,
            bundle,
            minPreKeys: opkAmount,
          );
    if (!published) {
      _log.warning('OMEMO bundle publish reported failure');
    }
    return id;
  }

  /// Conversations `regenerateKeys` for the **OMEMO** stack only.
  ///
  /// When [wipeOther] is true, the classic PEP device list is replaced with
  /// only our new id. OMEMO2 / PQ keys are untouched (use [regeneratePqOmemoKeys]).
  Future<int> regenerateOmemoKeys({bool wipeOther = false}) async {
    _omemo = null;
    _omemoInit = null;
    await deviceStore?.clear();
    final id = await ensureOmemoDevice();
    if (wipeOther) {
      await wipeOtherOmemoDevices();
    }
    _capabilities?.invalidateAll();
    return id;
  }

  /// Regenerate the **OMEMO2 / PQ** identity (classical IK + ML-DSA-87).
  Future<bool> regeneratePqOmemoKeys({bool wipeOther = false}) async {
    final pq = pqOmemo;
    final bare = myJid;
    if (pq == null || bare == null) return false;
    final classicId = omemo == null ? null : await omemo!.getDeviceId();
    final ok = await pq.regenerate(
      bareJid: bare,
      classicDeviceId: classicId,
      wipeOther: wipeOther,
    );
    if (ok) _capabilities?.invalidateAll();
    return ok;
  }

  /// Wipe other devices from the **classic OMEMO** PEP announcement only.
  ///
  /// Parallel to [PqOmemoManager.wipeOtherDevices] on PQ OMEMO.
  Future<bool> wipeOtherOmemoDevices() async {
    final manager = await _omemoOrCreate(myJid!);
    final id = await manager.getDeviceId();
    final bare = connection!.connectionSettings.jid.toBare();
    final publisher = omemoPubSub;
    if (publisher == null) {
      _log.warning('wipeOtherOmemoDevices: OMEMO PubSub unavailable');
      return false;
    }
    final ok = await publisher.publishOmemoDeviceIds(bare, {id});
    if (ok) {
      // Conversations wipeOtherPepDevices leaves only this id on PEP; the
      // local publish history must match or the next merge will treat the
      // wiped ids as still ours and put them back.
      await publisher.replacePublishedOmemoDevices({id});
      _capabilities?.invalidateAll();
    }
    return ok;
  }

  /// Wipe other devices from the **OMEMO2 / PQ** PEP announcement only
  /// (monocles stack-separate clear).
  Future<bool> wipeOtherPqOmemoDevices() async {
    final pq = pqOmemo;
    if (pq == null) return false;
    final ok = await pq.wipeOtherDevices();
    if (ok) _capabilities?.invalidateAll();
    return ok;
  }

  /// Tops the one-time-prekey pool back up to [target] and republishes the
  /// bundle. omemo_dart burns one OPK per new inbound session, so without
  /// this the pool drains and later sessions lose forward secrecy by
  /// falling back to the signed prekey.
  ///
  /// Call after [ensureOmemoDevice]; safe to call repeatedly.
  Future<int> replenishPrekeys({int target = 20}) async {
    final om = _omemo;
    if (om == null) return 0;
    // The manager commits the new pool through commitDevice under its lock.
    return (await om.replenishPreKeys(target)).length;
  }

  /// Creates and publishes our PQ OMEMO device.
  ///
  /// Safe to call when PQ OMEMO is unavailable; returns false then.
  Future<bool> initialisePqOmemo() async {
    final pq = pqOmemo;
    if (pq == null) return false;
    final bare = myJid;
    if (bare == null) return false;
    // Same registration id on both stacks (monocles); keys stay separate.
    final classicId = omemo == null ? null : await omemo!.getDeviceId();
    return pq.initialise(bare, classicDeviceId: classicId);
  }

  /// Whether our PQ bundle is published and ready to use.
  bool get pqOmemoReady => pqOmemo?.ready ?? false;

  /// Sends an OMEMO2 key-transport stanza (monocles
  /// `generateOmemo2KeyTransportMessage`): no body, a store hint and EME.
  Future<void> _sendPqKeyTransport(
    String bareJid,
    pqo.Omemo2EncryptedMessage message,
  ) async {
    final connection = this.connection;
    if (connection == null) return;
    await connection.sendStanza(
      StanzaDetails(
        Stanza.message(
          to: bareJid,
          type: 'chat',
          id: allocateStanzaId(),
          children: [
            PqEncryptedData(message).toXml(),
            pqStoreHint(),
            const EmeData(Track.pqOmemo, name: pqo.omemo2EmeName).toXML(),
          ],
        ),
        awaitable: false,
      ),
    );
  }

  /// Own PEP nodes we explicitly subscribe to after a fresh bind.
  ///
  /// Conversations / Gajim do **not** PubSub-subscribe to `*+notify` — that
  /// string is an Entity Caps disco feature only. Push notifications arrive
  /// because we advertise `…devicelist+notify` on presence `<c/>`. These
  /// bare-node subscribes keep our own list warm; peers are subscribed lazily.
  static const List<String> _subscribedPepNodes = <String>[
    omemoDefactoDevicesNode,
    ...omemoSpecDevicesNodes,
    pqo.omemo2DevicesNode,
    pqo.omemo2BundlesNode,
  ];

  /// Subscribes to our own OMEMO device list so the server pushes device
  /// changes to us (which also keeps our peers' lists fresh when they
  /// republish). Peer nodes are subscribed lazily on first use.
  Future<void> subscribeOwnPep() async {
    final own = myJid;
    if (own != null) await subscribePeerPep(JID.fromString(own));
  }

  /// Subscribes to one PEP node, logging — never propagating — a refusal.
  ///
  /// A subscription that fails is a missing push notification, not a broken
  /// session, and must not abort the other six.
  Future<void> _subscribePepNode(
    PubSubManager pm,
    JID bare,
    String node,
  ) async {
    try {
      final result = await pm.subscribe(bare, node);
      if (!result.isType<bool>() || !result.get<bool>()) {
        _log.fine('could not subscribe to $node: $result');
      }
    } catch (e) {
      _log.fine('could not subscribe to $node: $e');
    }
  }

  /// Subscribes to a peer's OMEMO device list so we learn about new devices
  /// immediately instead of waiting out the capability TTL.
  Future<void> subscribePeerPep(JID peer) async {
    final pm = pubsub;
    if (pm == null) return;
    final bare = peer.toBare();
    await Future.wait([
      for (final node in _subscribedPepNodes) _subscribePepNode(pm, bare, node),
    ]);
  }

  final _lastDeviceLists = <(String, String), String>{};
  void handleDeviceNotification(PubSubNotificationEvent event) {
    final node = event.item.node;
    if (!_subscribedPepNodes.contains(node)) {
      return;
    }
    final owner = JID.fromString(event.from).toBare();
    final key = (owner.toString(), node);
    final payloadXml = event.item.payload.toXml();
    if (_lastDeviceLists[key] == payloadXml &&
        omemoPubSub?.failures.restricted(owner.toString()) != true) {
      return;
    }
    _lastDeviceLists[key] = payloadXml;
    invalidateCapabilities(owner);
    final pq = pqOmemo;
    pq?.invalidatePeer(owner);
    if (pq != null && node == pqo.omemo2DevicesNode) {
      final payload = event.item.payload;
      final ids = pqo.omemo2DeviceListFromXml(
        payload.tag == 'devices' && payload.xmlns == pqo.omemo2Xmlns
            ? XmlDocument.parse(payload.toXml()).rootElement
            : null,
      );
      unawaited(
        pq.registerDevices(owner.toString(), ids).catchError((Object e) {
          _log.warning('could not apply OMEMO2 device list of $owner: $e');
        }),
      );
    }
    if (!_capabilityChanges.isClosed) _capabilityChanges.add(owner);
  }
}
