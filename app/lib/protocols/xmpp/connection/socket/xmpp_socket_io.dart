// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';
import 'package:moxxmpp/socket_tcp.dart';

import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/protocols/xmpp/connection/srv_resolver.dart';

/// TCP (+ optional SOCKS5) for native platforms.
///
/// [websocketUrl] is ignored — desktop/mobile keep Conversations-style TCP.
BaseSocketWrapper createXmppSocket({String? websocketUrl}) =>
    SrvFallbackSocketWrapper(srvLookup: _srvResolver.query);

/// Process-wide, so the rare SRV fallback reuses one HTTP client instead of
/// standing up a connection pool for every login attempt. Its client is created
/// on first query, i.e. only for domains that needed SRV at all.
final _srvResolver = DohSrvResolver();

/// SRV records for [name], or an empty list. Never throws.
typedef SrvLookup = Future<List<MoxSrvRecord>> Function(String name);

/// A [TCPSocketWrapper] that consults DNS SRV only after a direct connection
/// has already failed.
///
/// Upstream (and RFC 6120) look up SRV *first*, then fall back to the JID
/// domain. That order costs nothing when SRV comes from the system resolver.
/// Ours does not: this app resolves SRV over DNS-over-HTTPS (see
/// [DohSrvResolver]), which means every connect attempt would hand a third
/// party the XMPP domain the user is signing in to — including for the great
/// majority of servers that answer on their own address and never needed SRV.
class SrvFallbackSocketWrapper extends TCPSocketWrapper {
  SrvFallbackSocketWrapper({
    required this.srvLookup,
    TcpSocketConnect? connectSocket,
    TcpSocketSecure? secureSocket,
  }) : super(
         false,
         directFirst: true,
         connectSocket: connectSocket ?? appNetwork.openTcp,
         secureSocket: secureSocket ?? appNetwork.secureSocket,
       );

  final SrvLookup srvLookup;

  @override
  Future<List<MoxSrvRecord>> srvQuery(String domain, bool dnssec) =>
      srvLookup(domain);
}
