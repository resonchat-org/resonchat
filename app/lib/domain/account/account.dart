// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

enum ProtocolId { xmpp, matrix }

typedef AccountIdentity = (ProtocolId, String);

abstract interface class AccountConfig {
  ProtocolId get protocol;
  String get userId;
  String get defaultLabel;
  Map<String, dynamic> toJson();
}

/// Public account data. Credentials are only needed when opening a session.
abstract interface class Account {
  String get id;
  ProtocolId get protocol;
  String get userId;
  String get displayName;
  String get label;
  bool get enabled;
}
