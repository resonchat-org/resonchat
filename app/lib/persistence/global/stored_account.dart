// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';

/// An account record with its local ID, login configuration and enabled state.
///
/// Use the public [Account] interface in views that do not need credentials.
class StoredAccount implements Account {
  const StoredAccount({
    required this.id,
    required this.config,
    this.enabled = true,
    this.displayName = '',
  });

  @override
  final String id;
  final AccountConfig config;
  @override
  final bool enabled;
  @override
  final String displayName;
  @override
  ProtocolId get protocol => config.protocol;
  @override
  String get userId => config.userId;
  AccountIdentity get identity => (protocol, userId);
  @override
  String get label =>
      displayName.trim().isEmpty ? config.defaultLabel : displayName.trim();

  StoredAccount copyWith({
    String? id,
    AccountConfig? config,
    bool? enabled,
    String? displayName,
  }) => StoredAccount(
    id: id ?? this.id,
    config: config ?? this.config,
    enabled: enabled ?? this.enabled,
    displayName: displayName ?? this.displayName,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'protocol': protocol.name,
    ...config.toJson(),
    'enabled': enabled,
    if (displayName.trim().isNotEmpty) 'displayName': displayName.trim(),
  };

  factory StoredAccount.fromJson(Map<String, dynamic> json) {
    final protocol = ProtocolId.values.byName(json['protocol'] as String);
    return StoredAccount(
      id: json['id'] as String,
      config: switch (protocol) {
        ProtocolId.matrix => MatrixConfig.fromJson(json),
        ProtocolId.xmpp => XmppConfig.fromJson(json),
      },
      enabled: json['enabled'] as bool,
      displayName: (json['displayName'] as String?)?.trim() ?? '',
    );
  }
}

/// Random account id (Conversations-style UUID string).
String newAccountId() {
  final r = Random.secure();
  String hex(int n) => List.generate(
    n,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return '${hex(4)}-${hex(2)}-${hex(2)}-${hex(2)}-${hex(6)}';
}
