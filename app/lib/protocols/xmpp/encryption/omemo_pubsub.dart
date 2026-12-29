// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// PEP device lists and bundles for OMEMO and PQ OMEMO.

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_dart/omemo_dart.dart' show AxolotlBundle;
import 'package:omemo_pq/omemo_pq.dart'
    show
        Omemo2Bundle,
        omemo2BundlesNode,
        omemo2DeviceListFromXml,
        omemo2DeviceListToXml,
        omemo2DevicesNode,
        omemo2Xmlns;
import 'package:synchronized/synchronized.dart';
import 'package:xml/xml.dart';

import 'package:resonchat/protocols/xmpp/encryption/bounded.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/defacto.dart';

final Logger _log = Logger('OmemoPubSub');

/// Larger bursts have caused socket aborts and lost capability responses.
const int kBundleFetchConcurrency = 3;

/// How long one PQ OMEMO bundle fetch may take before that device is treated
/// as missing material. This is a send-path budget, not the 30 s device-list
/// budget: a message waiting on one wedged PEP IQ must fail closed in bounded
/// time rather than hold the composer.
const Duration kPqBundleDeadline = Duration(seconds: 8);

/// How long a device list may take before we treat it as unreadable.
///
/// **Thirty seconds, and twelve was a number that refused real contacts.** The
/// resolution is not one round-trip: every listed device needs its own bundle
/// probe, and a probe asks the de-facto node first and the spec node second, so
/// a device that publishes one dialect costs two IQs. At
/// [kBundleFetchConcurrency] — three, because a wider burst aborts the socket
/// (see above) — a contact with thirty-odd published ids, which is what an
/// account collects over a few reinstalls, spends twenty round-trips on the
/// sweep alone.
///
/// What a timeout produces is not a slow answer, it is *"we know nothing"*, and
/// that blocks sending (`TrackBlocked.unknownPeers`). So twelve seconds made a
/// busy but healthy contact unsendable, with a dialog that offers a substitute
/// track that cannot be carried out either. Thirty still turns a genuinely
/// stalled connection into a refusal the user can read and retry; it just no
/// longer converts a large device list into one.
const Duration kDeviceListDeadline = Duration(seconds: 30);

/// Validated bundles share the lifetime of the capability snapshot. Their
/// one-time prekeys are handed to the session builder at most once.
class ClassicDeviceList {
  ClassicDeviceList(
    this.devices, {
    required this.listReadable,
    Map<int, AxolotlBundle>? bundles,
  }) : _bundles = bundles ?? {};
  final Set<int> devices;
  final bool listReadable;
  final Map<int, AxolotlBundle> _bundles;
  String? fingerprint(int id) => _bundles[id]?.fingerprint;
  AxolotlBundle? takeBundle(int id) => _bundles.remove(id);
}

bool _missingNode(PubSubError error) =>
    error is ItemNotFoundError ||
    error is NodeNotFoundError ||
    error is NoItemReturnedError;

/// Reconciles each protocol's device list independently on the current stream.
class OmemoPubSub {
  OmemoPubSub(this._pubsub);

  final PubSubManager _pubsub;

  // Several peers can be prepared at once. Bound their combined traffic,
  // including concurrent foreground sends and background preparation.
  final _bundleSlots = List.generate(kBundleFetchConcurrency, (_) => Lock());
  int _nextBundleSlot = 0;
  Future<T> _withBundleSlot<T>(Future<T> Function() fetch) {
    final slot = _bundleSlots[_nextBundleSlot++ % _bundleSlots.length];
    return slot.synchronized(fetch);
  }

  /// Device ids on one PEP dialect node only (Conversations reads a single
  /// node before `publishOwnDeviceId`).
  Future<Set<int>> _fetchOmemoDeviceIdsFromNode(JID jid, String node) async {
    final listed = <int>{};
    final items = await _pubsub.getItems(jid, node);
    if (!items.isType<List<PubSubItem>>()) return listed;
    for (final item in items.get<List<PubSubItem>>()) {
      try {
        final doc = XmlDocument.parse(item.payload.toXml());
        final parsed = parseOmemoDeviceList(doc.rootElement);
        if (parsed != null) listed.addAll(parsed);
      } catch (_) {
        // Unreadable payload contributes nothing.
      }
    }
    return listed;
  }

  /// [jid]'s OMEMO devices whose bundle actually fetches, plus whether the
  /// device list itself could be read.
  ///
  /// The two answers must stay separate: "this contact publishes no
  /// devices" is a real, actionable answer, while "we could not read the
  /// list" means we know nothing and must not decide anything on that basis.
  Future<ClassicDeviceList> resolveOmemoDevices(JID jid) async {
    try {
      return await _resolveOmemoDevices(jid);
    } on TimeoutException {
      // The caller can only act on one of the two answers, so "we could not
      // read it in time" has to be the same answer as "we could not read it".
      // Returning the ids we happened to collect instead would be the dangerous
      // version: a partial list looks exactly like a complete one, so every
      // device that had not answered yet would read as "this contact has no such
      // device", and the send would go out encrypted to a subset — which is the
      // failure this project refuses to have, arrived at from the other
      // direction.
      //
      // So a timeout yields "we know nothing", the track blocks, and the user is
      // told the truth rather than handed a message addressed to a guess.
      //
      // Logged, because this is the one path where the app refuses to send and
      // the UI can only say "we could not check": without a line here there is
      // no record anywhere of *why*, which makes it the hardest failure in this
      // app to read from outside.
      _log.warning(
        'device list for $jid did not finish within $kDeviceListDeadline; '
        'treating it as unreadable, which blocks sending',
      );
      return ClassicDeviceList(const <int>{}, listReadable: false);
    }
  }

  Future<ClassicDeviceList> _resolveOmemoDevices(JID jid) {
    // The deadline is on the whole resolution, list reads included. Generous
    // enough that a slow server on a large account still answers, and short
    // enough that "Connecting…" is never what the user is looking at.
    return _resolveOmemoDevicesUnbounded(jid).timeout(kDeviceListDeadline);
  }

  Future<ClassicDeviceList> _resolveOmemoDevicesUnbounded(JID jid) async {
    final listed = <int>{};
    var listReadable = false;
    var allMissing = true;
    final started = DateTime.now();
    for (final node in [omemoDefactoDevicesNode, ...omemoSpecDevicesNodes]) {
      final items = await _pubsub.getItems(jid, node);
      if (!items.isType<List<PubSubItem>>()) {
        if (!_missingNode(items.get<PubSubError>())) allMissing = false;
        continue;
      }
      final published = items.get<List<PubSubItem>>();
      if (published.isEmpty) continue;
      allMissing = false;
      for (final item in published) {
        try {
          final doc = XmlDocument.parse(item.payload.toXml());
          final parsed = parseOmemoDeviceList(doc.rootElement);
          if (parsed == null) continue;
          listReadable = true;
          listed.addAll(parsed);
        } catch (_) {
          // A payload we cannot read simply contributes nothing.
        }
      }
    }
    if (!listReadable) {
      return ClassicDeviceList(const <int>{}, listReadable: allMissing);
    }

    // Both numbers, because the deadline above is a budget for the sweep and
    // the sweep is the only part whose cost grows with the contact's history.
    // "30 devices, 22 bundles" and "30 devices, 0 bundles" are the same
    // `reliable` value and completely different situations.
    _log.fine('$jid publishes ${listed.length} OMEMO device ids');

    // One round-trip per device, and *concurrently* rather than one after
    // another.
    //
    // The sequential version cost one network wait per published device id. A
    // contact whose account has accumulated forty of them — which is what a test
    // account does, and what any account does across years of reinstalls — took
    // around seventy seconds to resolve, and because the chat page resolves on
    // every rebuild the cost was re-paid continuously rather than once. That is
    // the whole of the "Connecting…" that looks like a hang, and of the idle
    // one-request-per-second trickle seen with nothing happening on screen.
    //
    // Bounded rather than unbounded: forty simultaneous IQs is its own kind of
    // bad manners, and a contact with four hundred devices would otherwise open
    // four hundred. The cap is high enough that a normal account finishes in one
    // round-trip's time and low enough to stay a polite client.
    final bundles = <int, AxolotlBundle>{};
    var completed = 0;
    await forEachBounded(listed, kBundleFetchConcurrency, (id) async {
      final bundle = await _readOmemoBundle(jid, id, requireReachable: true);
      if (bundle != null) bundles[id] = bundle;
      completed++;
    });
    _log.fine(
      '$jid: ${bundles.length} of ${listed.length} device bundles usable, '
      'took ${DateTime.now().difference(started).inMilliseconds}ms '
      '(budget ${kDeviceListDeadline.inSeconds}s)',
    );
    // An unreachable bundle cannot authorize skipping a member. Definitively
    // stale ids may coexist with usable devices on older installations.
    final complete =
        completed == listed.length && (listed.isEmpty || bundles.isNotEmpty);
    return ClassicDeviceList(
      bundles.keys.toSet(),
      listReadable: complete,
      bundles: bundles,
    );
  }

  /// Fetches one device's standard OMEMO bundle, or null when
  /// absent/malformed.
  ///
  /// omemo_dart has no bundle parser - it receives already-decoded bundles
  /// through an injected fetch function - so this is our own reader. It is
  /// the first code in the project to interpret a bundle written by another
  /// implementation, which is exactly where a wire-format assumption shows
  /// up; hence the two-dialect tolerance in `parseOmemoBundle`.
  ///
  // ── Per-stack publish history (OMEMO and PQ OMEMO are independent) ──────────────
  //
  // Not secret — these ids are on a public node — and deliberately separate
  // from the sealed key material: a user who clears their keys should still
  // have the previous ids remembered, because that is exactly the case where
  // the next merge must not put them back on the list.

  /// Classic OMEMO ids this installation has published.
  PublishedDeviceMemory? omemoDeviceMemory;

  /// OMEMO2 / PQ ids this installation has published.
  PublishedDeviceMemory? pqDeviceMemory;

  Future<Set<int>> publishedOmemoDeviceIds() =>
      _publishedIds(_omemoPublished, omemoDeviceMemory);

  Future<Set<int>> publishedPqDeviceIds() =>
      _publishedIds(_pqPublished, pqDeviceMemory);

  Future<void> notePublishedOmemoDevice(int id) =>
      _notePublished(id, _omemoPublished, omemoDeviceMemory);

  Future<void> notePublishedPqDevice(int id) =>
      _notePublished(id, _pqPublished, pqDeviceMemory);

  /// Wipe / regenerate: local history must match the singleton PEP list.
  Future<void> replacePublishedOmemoDevices(Set<int> ids) =>
      _replacePublished(ids, _omemoPublished, omemoDeviceMemory);

  Future<void> replacePublishedPqDevices(Set<int> ids) =>
      _replacePublished(ids, _pqPublished, pqDeviceMemory);

  final _omemoPublished = <int>{};
  final _pqPublished = <int>{};

  Future<Set<int>> _publishedIds(
    Set<int> memory,
    PublishedDeviceMemory? store,
  ) async {
    final loader = store?.load;
    if (loader == null) return memory;
    final stored = await loader();
    return {...memory, ...stored};
  }

  Future<void> _notePublished(
    int id,
    Set<int> memory,
    PublishedDeviceMemory? store,
  ) async {
    memory.add(id);
    await store?.save({...memory});
  }

  Future<void> _replacePublished(
    Set<int> ids,
    Set<int> memory,
    PublishedDeviceMemory? store,
  ) async {
    memory
      ..clear()
      ..addAll(ids);
    await store?.save({...memory});
  }

  Future<AxolotlBundle?> getOmemoBundle(JID jid, int deviceId) =>
      _readOmemoBundle(jid, deviceId, requireReachable: false);

  Future<AxolotlBundle?> _readOmemoBundle(
    JID jid,
    int deviceId, {
    required bool requireReachable,
  }) async {
    var unreachable = false;
    final nodes = [
      '$omemoDefactoBundlesNode:$deviceId',
      for (final n in omemoSpecBundlesNodes) '$n:$deviceId',
    ];
    for (final node in nodes) {
      final items = await _withBundleSlot(
        () => _pubsub.getItems(jid, node).timeout(kDeviceListDeadline),
      );
      if (!items.isType<List<PubSubItem>>()) {
        if (!_missingNode(items.get<PubSubError>())) unreachable = true;
        continue;
      }
      for (final item in items.get<List<PubSubItem>>()) {
        final AxolotlBundle bundle;
        try {
          final doc = XmlDocument.parse(item.payload.toXml());
          bundle = parseOmemoBundle(
            doc.rootElement,
            jid: jid.toBare().toString(),
            deviceId: deviceId,
          );
        } catch (_) {
          // Try the next item, then the next dialect.
          continue;
        }
        // Parsing is not reachability.
        //
        // An account accumulates devices — reinstalls, test runs, a signed
        // prekey rotated out from under its own signature — and every bundle
        // that no longer verifies is a device *no* client can open a session
        // with. Offering one to the session builder does not merely lose that
        // device: the failure is recorded as an error against the recipient,
        // and an error against the recipient cancels the send as a whole
        // (`canSendAllDevicesReached`). One dead entry is therefore enough to
        // make the contact unmessageable, which is exactly what the 33 dead
        // entries on the peer account did. Conversations skips such a device
        // and delivers to the rest; so do we.
        if (!omemoBundleUsable(bundle)) {
          _log.fine(
            '$jid:$deviceId: bundle on $node does not verify, '
            'skipping device',
          );
          continue;
        }
        return bundle;
      }
    }
    if (unreachable && requireReachable) throw StateError('Bundle unavailable');
    return null;
  }

  /// Publishes [ids] as our OMEMO device list in both dialects.
  ///
  /// Conversations' `publishDeviceIdsAndRefineAccessModel`: the caller decides
  /// whether [ids] is a merge (`publishOwnDeviceId`) or a wipe
  /// (`wipeOtherPepDevices` = singleton of our id).
  Future<bool> publishOmemoDeviceIds(JID bareJid, Set<int> ids) async {
    var listOk = false;
    for (final node in [omemoDefactoDevicesNode, ...omemoSpecDevicesNodes]) {
      final listResult = await _pubsub.publish(
        bareJid,
        node,
        XMLNode.fromString(deviceListToDefactoXml(ids).toXmlString()),
        id: 'current',
        options: const PubSubPublishOptions(accessModel: 'open'),
      );
      if (listResult.isType<bool>() && listResult.get<bool>()) listOk = true;
    }
    return listOk;
  }

  /// Conversations `publishBundlesIfNeeded` then `publishOwnDeviceIdIfNeeded`.
  ///
  /// Order matches Conversations: publish the bundle(s) first; only after a
  /// successful bundle write do we announce our device id. Each device-list
  /// node is retrieved and rewritten on its own (never a cross-dialect
  /// union — that resurrects ids a wipe already cleared on one node).
  ///
  /// Spec bundles are written directly. We do **not** call moxxmpp
  /// [OmemoManager.publishBundle]: that path retrieves and rewrites the
  /// device list a second time, undoing the per-node merge above.
  Future<bool> publishOmemoBundle(JID bareJid, AxolotlBundle bundle) async {
    final ourId = bundle.deviceId;

    final defactoBundle = await _pubsub.publish(
      bareJid,
      '$omemoDefactoBundlesNode:$ourId',
      XMLNode.fromString(bundleToDefactoXml(bundle).toXmlString()),
      id: 'current',
      options: const PubSubPublishOptions(accessModel: 'open', maxItems: '1'),
    );
    final defactoOk = defactoBundle.isType<bool>() && defactoBundle.get<bool>();

    var specOk = false;
    for (final node in omemoSpecBundlesNodes) {
      final specBundle = await _pubsub.publish(
        bareJid,
        node,
        axolotlBundleToXML(bundle),
        id: '$ourId',
        options: const PubSubPublishOptions(
          accessModel: 'open',
          maxItems: 'max',
        ),
      );
      if (specBundle.isType<bool>() && specBundle.get<bool>()) specOk = true;
    }

    // Conversations only announces after the bundle is current on PEP.
    if (!defactoOk && !specOk) return false;

    return publishOwnOmemoDeviceId(bareJid, ourId);
  }

  /// Conversations `publishBundlesIfNeeded` for the **classic** stack only.
  ///
  /// Fetches our published OMEMO bundle, compares identity / signed prekey /
  /// one-time stock to [local], and skips the PEP write when current. Still
  /// runs [publishOwnOmemoDeviceIdIfNeeded] when [announce] (same as Conv when
  /// the bundle was current). Never reads or writes OMEMO2 / PQ nodes.
  Future<bool> publishOmemoBundleIfNeeded(
    JID bareJid,
    AxolotlBundle local, {
    bool announce = true,
    bool force = false,
    int minPreKeys = 20,
  }) async {
    if (!force) {
      final remote = await getOmemoBundle(bareJid, local.deviceId);
      if (_omemoBundleCurrent(local, remote, minPreKeys: minPreKeys)) {
        _log.fine('classic OMEMO bundle ${local.deviceId} in PEP was current');
        if (!announce) return true;
        return publishOwnOmemoDeviceIdIfNeeded(bareJid, local.deviceId);
      }
    }
    final ok = await publishOmemoBundle(bareJid, local);
    if (ok) await notePublishedOmemoDevice(local.deviceId);
    return ok;
  }

  /// Conversations `publishOwnDeviceIdIfNeeded` — classic device list only.
  Future<bool> publishOwnOmemoDeviceIdIfNeeded(JID bareJid, int ourId) async {
    for (final node in [omemoDefactoDevicesNode, ...omemoSpecDevicesNodes]) {
      final ids = await _fetchOmemoDeviceIdsFromNode(bareJid, node);
      if (!ids.contains(ourId)) {
        final ok = await publishOwnOmemoDeviceId(bareJid, ourId);
        if (ok) await notePublishedOmemoDevice(ourId);
        return ok;
      }
    }
    _log.fine('classic OMEMO device $ourId already on every device-list node');
    return true;
  }

  /// Merge [ourId] onto each classic device-list node (per-node, never unioned
  /// with OMEMO2).
  Future<bool> publishOwnOmemoDeviceId(JID bareJid, int ourId) async {
    final ours = await publishedOmemoDeviceIds();
    var listOk = false;
    for (final node in [omemoDefactoDevicesNode, ...omemoSpecDevicesNodes]) {
      final ids = await _fetchOmemoDeviceIdsFromNode(bareJid, node);
      ids.removeWhere((id) => id != ourId && ours.contains(id));
      ids.add(ourId);
      final listResult = await _pubsub.publish(
        bareJid,
        node,
        XMLNode.fromString(deviceListToDefactoXml(ids).toXmlString()),
        id: 'current',
        options: const PubSubPublishOptions(accessModel: 'open'),
      );
      if (listResult.isType<bool>() && listResult.get<bool>()) listOk = true;
    }
    return listOk;
  }

  /// Publishes [ids] as our OMEMO2 / PQ device list (PQ OMEMO PEP only).
  ///
  /// Parallel to [publishOmemoDeviceIds]. Caller chooses merge vs wipe
  /// (singleton of our id).
  Future<bool> publishPqDeviceIds(JID bareJid, Set<int> ids) async {
    final listResult = await _pubsub.publish(
      bareJid,
      omemo2DevicesNode,
      XMLNode.fromString(omemo2DeviceListToXml(ids).toXmlString()),
      id: 'current',
      options: const PubSubPublishOptions(accessModel: 'open'),
    );
    if (!listResult.isType<bool>() || !listResult.get<bool>()) return false;
    return true;
  }

  /// Publishes our OMEMO2 / PQ bundle (item id = [deviceId]) to
  /// [omemo2BundlesNode]. Announcing the device id is a separate step
  /// ([publishOwnPqDeviceIdIfNeeded]), as in monocles.
  Future<bool> publishPqBundle(
    JID bareJid,
    int deviceId,
    Omemo2Bundle bundle,
  ) async {
    final result = await _pubsub.publish(
      bareJid,
      omemo2BundlesNode,
      XMLNode.fromString(bundle.toXml().toXmlString()),
      id: '$deviceId',
      options: const PubSubPublishOptions(accessModel: 'open', maxItems: 'max'),
    );
    return result.isType<bool>() && result.get<bool>();
  }

  /// Announce our OMEMO2 device id only when missing from the PQ OMEMO list.
  Future<bool> publishOwnPqDeviceIdIfNeeded(JID bareJid, int ourId) async {
    final listed = await fetchPqDeviceIds(bareJid);
    if (listed.listReadable && listed.devices.contains(ourId)) {
      _log.fine('OMEMO2 device $ourId already on device list');
      return true;
    }
    final ok = await publishOwnPqDeviceId(bareJid, ourId);
    if (ok) await notePublishedPqDevice(ourId);
    return ok;
  }

  /// Merge [ourId] onto the OMEMO2 device list (PQ OMEMO only).
  Future<bool> publishOwnPqDeviceId(JID bareJid, int ourId) async {
    final ours = await publishedPqDeviceIds();
    final ids = (await fetchPqDeviceIds(bareJid)).devices;
    ids.removeWhere((id) => id != ourId && ours.contains(id));
    ids.add(ourId);
    return publishPqDeviceIds(bareJid, ids);
  }

  /// OMEMO2 device ids published on the PQ OMEMO PEP node — list only.
  ///
  /// Matches monocles `omemo2DeviceIds`: a non-empty list means the contact
  /// is on OMEMO2. Bundle reachability is checked later at encrypt time
  /// ([loadPqDevices]), never folded into this answer and never intersected
  /// with the classic axolotl device list.
  Future<({Set<int> devices, bool listReadable})> fetchPqDeviceIds(
    JID jid,
  ) async {
    final items = await () async {
      try {
        // A pubsub query issued while the connection is dropping can be queued
        // with an awaiter moxxmpp never resolves. This lookup is used to decide
        // whether a send may proceed, so "we could not read it" must arrive in
        // bounded time rather than pinning every later send for this contact.
        return await _pubsub
            .getItems(jid, omemo2DevicesNode)
            .timeout(kDeviceListDeadline);
      } on TimeoutException {
        return null;
      }
    }();
    if (items == null) {
      return (devices: <int>{}, listReadable: false);
    }
    if (!items.isType<List<PubSubItem>>()) {
      // No node / no item is an empty list, not an unreadable one.
      final error = items.get<PubSubError>();
      return (devices: <int>{}, listReadable: _missingNode(error));
    }
    // monocles `IqParser.itemCarrying(items, "devices", OMEMO2)`.
    for (final item in items.get<List<PubSubItem>>()) {
      final payload = item.payload;
      if (payload.tag != 'devices' || payload.xmlns != omemo2Xmlns) continue;
      try {
        final el = XmlDocument.parse(payload.toXml()).rootElement;
        return (devices: omemo2DeviceListFromXml(el), listReadable: true);
      } catch (_) {
        return (devices: <int>{}, listReadable: false);
      }
    }
    return (
      devices: <int>{},
      listReadable: items.get<List<PubSubItem>>().isEmpty,
    );
  }

  /// One device's OMEMO2 bundle, parsed like monocles `IqParser.omemo2Bundle`
  /// (null when the parser refuses it). [reachable] is false on a timeout or
  /// a PubSub error other than "no such item": the server copy is unknown.
  Future<({Omemo2Bundle? bundle, bool reachable})> fetchPqBundle(
    JID jid,
    int deviceId,
  ) async {
    final Result<PubSubError, PubSubItem> res;
    try {
      res = await _withBundleSlot(
        () => _pubsub
            .getItem(jid, omemo2BundlesNode, '$deviceId')
            .timeout(kPqBundleDeadline),
      );
    } on TimeoutException {
      _log.warning('PQ bundle for $jid:$deviceId timed out');
      return (bundle: null, reachable: false);
    }
    if (!res.isType<PubSubItem>()) {
      final error = res.get<PubSubError>();
      return (bundle: null, reachable: _missingNode(error));
    }
    try {
      final el = XmlDocument.parse(res.get<PubSubItem>().payload.toXml())
          .rootElement;
      final bundle = Omemo2Bundle.fromXml(el);
      if (bundle == null) {
        _log.warning('PQ bundle for $jid:$deviceId refused by the parser');
      }
      return (bundle: bundle, reachable: true);
    } catch (e) {
      _log.warning('PQ bundle parse failed for $jid:$deviceId: $e');
      return (bundle: null, reachable: true);
    }
  }

  /// [fetchPqBundle] without the reachability distinction.
  Future<Omemo2Bundle?> getPqBundle(JID jid, int deviceId) async =>
      (await fetchPqBundle(jid, deviceId)).bundle;

  /// Conversations bundle reconcile: IK + SPK match, and enough published
  /// one-time prekeys still held locally ([minPreKeys], Conv NUM_KEYS_TO_PUBLISH).
  static bool _omemoBundleCurrent(
    AxolotlBundle local,
    AxolotlBundle? remote, {
    required int minPreKeys,
  }) {
    if (remote == null) return false;
    if (remote.identityKeyEncoded != local.identityKeyEncoded) return false;
    if (remote.signedPreKeyId != local.signedPreKeyId) return false;
    if (remote.signedPreKeyPublicEncoded != local.signedPreKeyPublicEncoded) {
      return false;
    }
    if (remote.signedPreKeySignatureEncoded !=
        local.signedPreKeySignatureEncoded) {
      return false;
    }
    // A legacy PEP bundle can hold thousands of prekeys after the old
    // append-only replenish. Republish when PEP has more than the bounded
    // local bundle so the oversized document is actually replaced.
    if (remote.preKeysEncoded.length > local.preKeysEncoded.length) {
      return false;
    }
    var matching = 0;
    for (final e in remote.preKeysEncoded.entries) {
      if (local.preKeysEncoded[e.key] == e.value) matching++;
    }
    final need = minPreKeys <= 0 ? 0 : minPreKeys;
    if (need == 0) return true;
    // Local already topped up: republish when PEP stock is short or missing
    // ids we now hold (Conversations `newKeys > 0`).
    if (matching < need) return false;
    final hasUnpublished = local.preKeysEncoded.keys.any(
      (id) => !remote.preKeysEncoded.containsKey(id),
    );
    return !hasUnpublished;
  }
}

/// Where the set of published device ids is kept across restarts.
class PublishedDeviceMemory {
  const PublishedDeviceMemory({required this.load, required this.save});

  final Future<Set<int>> Function() load;
  final Future<void> Function(Set<int>) save;
}
