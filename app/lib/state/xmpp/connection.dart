// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

/// Primary [XmppService] when a session is open.
final Provider<XmppService?> xmppServiceOrNullProvider = Provider<XmppService?>(
  (ref) {
    return ref.watch(
      accountHubProvider.select((hub) => hub.firstXmppSession?.xmpp),
    );
  },
);
