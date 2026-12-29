// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Browser network path: HTTP uses the browser stack. XMPP TCP/SOCKS is not
// available — connect uses WebSocket + host-meta (see [createXmppSocket]).

import 'package:http/http.dart' as http;

import 'package:resonchat/net/socks5_config.dart';

/// Browsers control routing for both HTTP and WebSocket.
class AppNetwork {
  void suspend() {}
  void resume() {}
  Socks5ProxyConfig get config => Socks5ProxyConfig.disabled;
  set config(Socks5ProxyConfig _) {}
  Stream<void> get routeChanges => const Stream.empty();

  /// Browser [http.Client] (no custom TCP / SOCKS).
  http.Client createHttpClient() => http.Client();
}

final appNetwork = AppNetwork();
