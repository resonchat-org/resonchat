// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/account/account.dart';

/// Global sharing choices. Protocol-specific options are ignored by other sessions.
enum StatusSharing {
  presence('share_status'),
  readReceipts('pref_read_receipts'),
  typing('pref_chat_states'),
  deliveryReceipts('pref_delivery_receipts', xmppOnly: true),
  timeZone('share_zone', xmppOnly: true, defaultValue: false);

  const StatusSharing(
    this.key, {
    this.defaultValue = true,
    this.xmppOnly = false,
  });
  final String key;
  final bool defaultValue, xmppOnly;

  bool appliesTo(ProtocolId protocol) =>
      !xmppOnly || protocol == ProtocolId.xmpp;
}
