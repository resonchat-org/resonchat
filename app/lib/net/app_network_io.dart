// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Unified outbound network path (Conversations `SocksSocketFactory` +
// `HttpConnectionManager.getProxy`): every TCP and HTTP hop goes through
// [openTcp], so SOCKS5 is configured once instead of per call site.

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:logging/logging.dart';

import 'package:resonchat/net/socks5.dart';
import 'package:resonchat/net/socks5_config.dart';

/// XMPP, Matrix and auxiliary HTTP services share one outbound route.
class AppNetwork {
  AppNetwork({this._config = Socks5ProxyConfig.disabled});

  final _log = Logger('AppNetwork');
  Socks5ProxyConfig _config;

  int _generation = 0;
  bool _offline = false;
  final _suspensions = StreamController<void>.broadcast(sync: true);

  void suspend() {
    if (_offline) return;
    _offline = true;
    _generation++;
    _suspensions.add(null);
  }

  void resume() => _offline = false;

  final _routeChanges = StreamController<void>.broadcast(sync: true);
  Stream<void> get routeChanges => _routeChanges.stream;

  Socks5ProxyConfig get config => _config;

  set config(Socks5ProxyConfig value) {
    if (_config == value) return;
    final changed = _config.enabled || value.enabled;
    _config = value;
    if (changed) _routeChanges.add(null);
    _log.info(
      value.enabled
          ? 'SOCKS5 proxy on ${value.host}:${value.port}'
          : 'SOCKS5 proxy off',
    );
  }

  /// Plain TCP to [host]:[port], optionally via SOCKS5 CONNECT.
  Future<Socket> openTcp(String host, int port, {Duration? timeout}) async {
    if (_offline) throw const SocketException('Offline');
    final generation = _generation;
    final socket = await _connect(host, port, timeout);
    if (_offline || generation != _generation) {
      socket.destroy();
      throw const SocketException('Connection cancelled');
    }
    return socket;
  }

  Future<Socket> _connect(String host, int port, Duration? timeout) async {
    final cfg = _config;
    final wait = timeout ?? const Duration(seconds: 15);
    if (!cfg.enabled) {
      return Socket.connect(host, port, timeout: wait);
    }
    final proxyHost = cfg.host.trim().isEmpty ? '127.0.0.1' : cfg.host.trim();
    final elapsed = Stopwatch()..start();
    final proxy = await Socket.connect(proxyHost, cfg.port, timeout: wait);
    final socks = SocksSocket(proxy);
    try {
      await socks5Handshake(
        socks,
        destination: host,
        port: port,
      ).timeout(wait - elapsed.elapsed);
      return socks;
    } catch (e) {
      _log.warning('SOCKS5 CONNECT $host:$port via $proxyHost:${cfg.port}: $e');
      socks.destroy();
      rethrow;
    }
  }

  /// TLS for a socket from [openTcp] (plain or [SocksSocket]).
  Future<SecureSocket> secureSocket(
    Socket socket, {
    dynamic host,
    List<String>? supportedProtocols,
    bool Function(X509Certificate certificate)? onBadCertificate,
  }) {
    if (socket is SocksSocket) {
      return socket.secure(
        host: host,
        supportedProtocols: supportedProtocols,
        onBadCertificate: onBadCertificate,
      );
    }
    return SecureSocket.secure(
      socket,
      host: host,
      supportedProtocols: supportedProtocols,
      onBadCertificate: onBadCertificate,
    );
  }

  /// Callers own the client. It remains usable when the proxy changes.
  http.Client createHttpClient() => _RoutedClient(this);

  IOClient _createPool() {
    // Route selection is handled by openTcp. An additional environment HTTP
    // proxy would make dart:io negotiate a second tunnel over this socket.
    final io = HttpClient()..findProxy = (_) => 'DIRECT';
    io.connectionFactory = (uri, _, _) async {
      Socket? raw;
      var cancelled = false;
      Future<Socket> connect() async {
        final socket = raw = await openTcp(uri.host, uri.port);
        if (cancelled) {
          socket.destroy();
          throw const SocketException('Connection cancelled');
        }
        return uri.scheme == 'https'
            ? await secureSocket(socket, host: uri.host)
            : socket;
      }

      return ConnectionTask.fromSocket(connect(), () {
        cancelled = true;
        raw?.destroy();
      });
    };
    return IOClient(io);
  }
}

/// A Matrix sync or DoH client can outlive many proxy changes. Closing its
/// pool also interrupts long polls. Only the caller can retry a request.
class _RoutedClient extends http.BaseClient {
  _RoutedClient(this._network) {
    _subscription = _network.routeChanges.listen((_) => _reset());
    _suspend = _network._suspensions.stream.listen((_) => _reset());
  }

  final AppNetwork _network;
  late final StreamSubscription<void> _subscription;
  late final StreamSubscription<void> _suspend;
  IOClient? _pool;
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_network._offline) throw http.ClientException('Offline', request.url);
    if (_closed) throw http.ClientException('Client closed', request.url);
    return (_pool ??= _network._createPool()).send(request);
  }

  void _reset() {
    _pool?.close();
    _pool = null;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_subscription.cancel());
    unawaited(_suspend.cancel());
    _reset();
  }
}

/// Process-wide instance; configured before sessions are created.
final appNetwork = AppNetwork();
