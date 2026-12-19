// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/negotiation.dart';

ChatCapabilities caps({
  required Set<int> devices,
  Set<int>? peer,
  Set<int>? omemo,
  Set<int> pq = const {},
  bool classicReliable = true,
  bool pqReliable = true,
  EncMode mode = EncMode.standardOmemo,
}) => ChatCapabilities(
  mode: mode,
  recipientDevices: devices,
  peerDevices: peer ?? devices,
  omemoDevices: omemo ?? devices,
  pqDevices: pq,
  checkedAt: DateTime(2026),
  reliable: classicReliable || pqReliable,
  classicReliable: classicReliable,
  pqReliable: pqReliable,
);
