// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

enum ProtocolId { xmpp, matrix }

enum ConnectionStatus { disconnected, connecting, connected }

/// The protocol and remote user ID used to recognize a returning account.
typedef AccountIdentity = (ProtocolId, String);

/// Login settings for a single protocol.
///
/// Serialized values can include credentials.
abstract interface class AccountConfig {
  ProtocolId get protocol;
  String get userId;

  /// The sign-in password, if available. Session-based logins may omit it.
  String? get password;

  String get defaultLabel;
  Map<String, dynamic> toJson();
}

/// Public account data available to views without exposing credentials.
abstract interface class Account {
  /// The local identifier used for storage and routing across sessions.
  String get id;
  ProtocolId get protocol;
  String get userId;
  String get displayName;
  String get label;
  bool get enabled;
}

/// Global sharing choices. Protocol-specific options are ignored by other sessions.
enum StatusSharing {
  presence('share_status', true),
  readReceipts('pref_read_receipts', true),
  typing('pref_chat_states', true),
  deliveryReceipts('pref_delivery_receipts', true, xmppOnly: true),
  appInfo('share_app_info', true),
  osInfo('share_os_info', true, strictDefaultValue: false),
  timeZone('share_zone', true, xmppOnly: true, strictDefaultValue: false);

  const StatusSharing(
    this.key,
    this.defaultValue, {
    this.strictDefaultValue,
    this.xmppOnly = false,
  });
  final String key;
  final bool defaultValue, xmppOnly;
  final bool? strictDefaultValue;

  bool appliesTo(ProtocolId protocol) =>
      !xmppOnly || protocol == ProtocolId.xmpp;
}
