// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/account/account.dart';

/// The SDK persists the device, not the sign-in password.
class MatrixConfig implements AccountConfig {
  const MatrixConfig(this.userId, {this.serverOverride, this.password});

  @override
  final String userId;
  final Uri? serverOverride;
  @override
  final String? password;

  Uri get server => serverOverride ?? Uri.https(mx.UserId(userId).domain!);

  static bool validUserId(String id) =>
      mx.UserId(id).isValid &&
      id.indexOf(':') > 1 &&
      !id.contains(RegExp(r'\s'));

  static Uri? parseServer(String host) {
    final input = host.trim();
    if (input.isEmpty || input.contains(RegExp(r'\s'))) return null;
    final uri = Uri.tryParse(input.contains('://') ? input : 'https://$input');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.port < 1 ||
        uri.port > 65535) {
      return null;
    }
    return uri;
  }

  factory MatrixConfig.login(String raw, String password, {String? host}) {
    final id = raw.trim();
    if (!validUserId(id)) throw const FormatException('Invalid Matrix ID');
    final override = host?.trim() ?? '';
    final server = parseServer(override);
    if (override.isNotEmpty && server == null) {
      throw const FormatException('Invalid homeserver');
    }
    return MatrixConfig(id, serverOverride: server, password: password);
  }

  @override
  ProtocolId get protocol => ProtocolId.matrix;
  @override
  String get defaultLabel => mx.UserId(userId).localpart;
  @override
  Map<String, dynamic> toJson() => {
    'userId': userId,
    if (serverOverride != null) 'server': serverOverride.toString(),
  };
  factory MatrixConfig.fromJson(Map<String, dynamic> json) => MatrixConfig(
    json['userId'] as String,
    serverOverride: json['server'] == null
        ? null
        : Uri.parse(json['server'] as String),
  );
}
