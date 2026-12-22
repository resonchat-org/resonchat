// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/protocols/xmpp/roster/channel_discovery.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

typedef DirectorySearch = ({
  String accountId,
  ChannelDiscoveryMethod method,
  String query,
});

final _discoveryProvider = Provider.autoDispose
    .family<ChannelDiscoveryService?, String>((ref, id) {
      final session = ref.watch(accountSessionProvider(id));
      return session is XmppSession
          ? ChannelDiscoveryService(xmpp: session.xmpp)
          : null;
    });

// Null requests consent before sending a query to the public directory.
// Switching accounts or submitting a new query detaches the previous request.
final xmppDirectoryProvider = FutureProvider.autoDispose
    .family<List<PublicChannel>?, DirectorySearch>((ref, search) async {
      final service = ref.watch(_discoveryProvider(search.accountId));
      if (service == null) return const [];
      if (search.method == ChannelDiscoveryMethod.jabberNetwork &&
          !await loadChannelDiscoveryOptIn()) {
        return null;
      }
      return service.discover(search.query, method: search.method);
    });
