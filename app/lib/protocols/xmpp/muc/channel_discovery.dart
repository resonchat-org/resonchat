// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Public channel discovery (Conversations ChannelDiscoveryService):
// - LOCAL_SERVER: XEP-0030 disco#items on MUC hosts + disco#info per room
// - JABBER_NETWORK: HTTP Muclumbus API at search.jabber.network

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';

const prefChannelDiscoveryMethodKey = 'pref_channel_discovery_method';
const prefChannelDiscoveryOptInKey = 'pref_channel_discovery_opt_in';

/// Conversations `Config.CHANNEL_DISCOVERY`.
const muclumbusBaseUrl = 'https://search.jabber.network';

enum ChannelDiscoveryMethod {
  jabberNetwork,
  localServer;

  String get stored => switch (this) {
    ChannelDiscoveryMethod.jabberNetwork => 'jabber_network',
    ChannelDiscoveryMethod.localServer => 'local_server',
  };

  static ChannelDiscoveryMethod parse(String? raw) {
    switch (raw) {
      case 'local_server':
        return ChannelDiscoveryMethod.localServer;
      case 'jabber_network':
      default:
        return ChannelDiscoveryMethod.jabberNetwork;
    }
  }
}

/// One public room from disco or Muclumbus (Conversations `Room`).
class PublicChannel {
  const PublicChannel({
    required this.address,
    required this.name,
    required this.description,
    this.language,
    this.numberOfUsers = 0,
  });

  final String address;
  final String name;
  final String description;
  final String? language;
  final int numberOfUsers;

  String get displayName => name.trim().isEmpty
      ? (address.contains('@') ? address.split('@').first : address)
      : name;

  bool matches(String needle) {
    if (needle.isEmpty) return true;
    final n = needle.toLowerCase();
    return name.toLowerCase().contains(n) ||
        description.toLowerCase().contains(n) ||
        address.toLowerCase().contains(n);
  }

  /// Conversations `Room.of` from disco#info + muc#roominfo.
  static PublicChannel? fromDiscoInfo(JID jid, DiscoInfo info) {
    Identity? identity;
    for (final i in info.identities) {
      if (i.category == 'conference') {
        identity = i;
        break;
      }
    }
    identity ??= info.identities.isEmpty ? null : info.identities.first;

    DataForm? roomInfo;
    for (final form in info.extendedInfo) {
      final ft = form.getFieldByVar(formVarFormType);
      if (ft?.type == 'hidden' &&
          ft!.values.isNotEmpty &&
          ft.values.first == roomInfoFormType) {
        roomInfo = form;
        break;
      }
    }

    String? field(String varName) {
      final values = roomInfo?.getFieldByVar(varName)?.values;
      if (values == null || values.isEmpty) return null;
      final v = values.first.trim();
      return v.isEmpty ? null : v;
    }

    final roomName = field('muc#roomconfig_roomname');
    final description = field('muc#roominfo_description') ?? '';
    final language = field('muc#roominfo_lang');
    final occupants = int.tryParse(field('muc#roominfo_occupants') ?? '') ?? 0;
    final name = (roomName != null && roomName.isNotEmpty)
        ? roomName
        : (identity?.name ?? '');

    return PublicChannel(
      address: jid.toBare().toString(),
      name: name,
      description: description,
      language: language,
      numberOfUsers: occupants,
    );
  }

  static PublicChannel? fromMuclumbusJson(Map<String, dynamic> json) {
    final address = json['address']?.toString() ?? '';
    if (address.isEmpty) return null;
    final users = json['nusers'];
    return PublicChannel(
      address: address,
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      language: json['language']?.toString(),
      numberOfUsers: users is num && users.isFinite
          ? users.toInt()
          : int.tryParse('$users') ?? 0,
    );
  }
}

Future<ChannelDiscoveryMethod> loadChannelDiscoveryMethod([
  GlobalDatabase? prefs,
]) async {
  final db = prefs ?? globalDatabase;
  return ChannelDiscoveryMethod.parse(
    await db.preferencesDao.getString(prefChannelDiscoveryMethodKey),
  );
}

Future<void> saveChannelDiscoveryMethod(
  ChannelDiscoveryMethod method, [
  GlobalDatabase? prefs,
]) async {
  final db = prefs ?? globalDatabase;
  await db.preferencesDao.setString(
    prefChannelDiscoveryMethodKey,
    method.stored,
  );
}

Future<bool> loadChannelDiscoveryOptIn([GlobalDatabase? prefs]) async {
  final db = prefs ?? globalDatabase;
  return (await db.preferencesDao.getString(prefChannelDiscoveryOptInKey)) ==
      '1';
}

Future<void> saveChannelDiscoveryOptIn(
  bool optedIn, [
  GlobalDatabase? prefs,
]) async {
  final db = prefs ?? globalDatabase;
  await db.preferencesDao.setString(
    prefChannelDiscoveryOptInKey,
    optedIn ? '1' : '0',
  );
}

/// Discovers public channels like Conversations `ChannelDiscoveryService`.
class ChannelDiscoveryService {
  ChannelDiscoveryService({
    required this.xmpp,
    http.Client Function()? clientFactory,
    this.muclumbusBase = muclumbusBaseUrl,
  }) : _clientFactory = clientFactory ?? appNetwork.createHttpClient;

  final XmppService xmpp;
  final http.Client Function() _clientFactory;
  final String muclumbusBase;

  // A local search always fetches the same directory. Share both the
  // in-flight request and its snapshot for the lifetime of this page/stream.
  DiscoManager? _source;
  Future<List<PublicChannel>>? _local;
  final _public = <String, Future<List<PublicChannel>>>{};
  final _clients = <http.Client>{};
  bool _closed = false;

  void dispose() {
    _closed = true;
    for (final client in _clients) {
      client.close();
    }
    _clients.clear();
    _public.clear();
    _local = null;
  }

  Future<List<PublicChannel>> discover(
    String query, {
    required ChannelDiscoveryMethod method,
  }) async {
    final q = query.trim();
    if (_closed) return const [];
    if (method == ChannelDiscoveryMethod.jabberNetwork) {
      final request = _public.putIfAbsent(q, () => _discoverMuclumbus(q));
      try {
        return List.of(await request);
      } catch (_) {
        if (identical(request, _public[q])) _public.remove(q);
        rethrow;
      }
    }
    final dm = xmpp.disco;
    if (dm == null) throw StateError('Directory unavailable');
    if (!identical(_source, dm)) {
      _source = dm;
      _local = null;
    }
    final request = _local ??= _discoverLocal(dm);
    try {
      final rooms = await request;
      return rooms.where((room) => room.matches(q)).toList();
    } catch (_) {
      if (identical(request, _local)) _local = null;
      rethrow;
    }
  }

  Future<List<PublicChannel>> _discoverMuclumbus(String query) async {
    final client = _clientFactory();
    _clients.add(client);
    try {
      final list = query.isEmpty;
      final request = list
          ? client.get(Uri.parse('$muclumbusBase/api/1.0/rooms/unsafe?p=1'))
          : client.post(
              Uri.parse('$muclumbusBase/api/1.0/search'),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'keywords': [query],
              }),
            );
      final response = await request.timeout(const Duration(seconds: 20));
      if (_closed) return const [];
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw http.ClientException('Directory HTTP ${response.statusCode}');
      }
      final body = jsonDecode(response.body);
      final result = !list && body is Map ? body['result'] : body;
      if (result is! Map || result['items'] is! List) {
        throw const FormatException('Invalid directory response');
      }
      return _sorted(
        (result['items'] as List)
            .whereType<Map>()
            .map(
              (e) =>
                  PublicChannel.fromMuclumbusJson(Map<String, dynamic>.from(e)),
            )
            .whereType<PublicChannel>(),
      );
    } finally {
      if (_clients.remove(client)) client.close();
    }
  }

  bool _active(DiscoManager dm) => !_closed && identical(xmpp.disco, dm);

  Future<List<PublicChannel>> _discoverLocal(DiscoManager dm) async {
    if (dm.mucServices.isEmpty) {
      final sweep = await dm.ensureDiscoSweep();
      if (!_active(dm)) return const [];
      if (sweep.isType<DiscoError>() && dm.mucServices.isEmpty) {
        throw StateError('Discovery failed');
      }
    }
    final rooms = <PublicChannel>[];
    final seen = <JID>{};
    var available = false;
    final services = dm.mucServices.toSet();
    for (final service in services) {
      if (!_active(dm)) return const [];
      final result = await dm.discoItemsQuery(service);
      if (!result.isType<List<DiscoItem>>()) continue;
      available = true;
      final items = result
          .get<List<DiscoItem>>()
          .map((item) => item.jid.toBare())
          .where(seen.add)
          .toList();
      // Stop issuing IQs if the directory was closed or the account changed.
      const batch = 4;
      for (var i = 0; i < items.length; i += batch) {
        if (!_active(dm)) return const [];
        final chunk = await Future.wait(
          items.skip(i).take(batch).map((jid) => _discoverRoom(dm, jid)),
        );
        rooms.addAll(chunk.whereType<PublicChannel>());
      }
    }
    if (!_active(dm)) return const [];
    if ((services.isNotEmpty && !available) ||
        (seen.isNotEmpty && rooms.isEmpty)) {
      throw StateError('Room list unavailable');
    }
    return _sorted(rooms);
  }

  Future<PublicChannel?> _discoverRoom(DiscoManager dm, JID roomJid) async {
    final infoResult = await dm.discoInfoQuery(roomJid, shouldCache: false);
    if (!infoResult.isType<DiscoInfo>()) return null;
    return PublicChannel.fromDiscoInfo(roomJid, infoResult.get<DiscoInfo>());
  }

  List<PublicChannel> _sorted(Iterable<PublicChannel> rooms) {
    final list = rooms.toList();
    list.sort((a, b) {
      final byUsers = b.numberOfUsers.compareTo(a.numberOfUsers);
      if (byUsers != 0) return byUsers;
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (byName != 0) return byName;
      return a.address.toLowerCase().compareTo(b.address.toLowerCase());
    });
    return list;
  }
}
