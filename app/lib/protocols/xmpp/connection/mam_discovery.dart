// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/connection/reconnect_backoff.dart';

/// Whether the account archive advertises MAM on a verifiable entity.
///
/// XEP-0313 exposes a user's archive on their bare JID, so that is probed.
/// Some deployments also (or only) publish MAM on the server domain; that
/// explicit advertisement is accepted as a compatibility fallback. Only
/// [mamXmlns] counts: server offline-storage features are not evidence of an
/// archive.
///
/// Both probes start together and are bounded by [timeout]; a failed or silent
/// probe counts as unavailable, and a true answer finishes immediately without
/// waiting for the other probe.
Future<bool> discoverAccountMam({
  required JID account,
  required JID server,
  required Future<bool> Function(JID entity, String feature) supportsFeature,
  Duration timeout = connectDiscoTimeout,
}) {
  final accountBare = account.toBare();
  final targets = <JID>[accountBare, if (server != accountBare) server];
  final result = Completer<bool>();
  var remaining = targets.length;
  for (final entity in targets) {
    Future<bool> probe() async {
      try {
        return await supportsFeature(entity, mamXmlns).timeout(timeout);
      } on TimeoutException {
        return false;
      } catch (_) {
        return false;
      }
    }

    unawaited(
      probe().then((supported) {
        if (result.isCompleted) return;
        if (supported) {
          result.complete(true);
        } else if (--remaining == 0) {
          result.complete(false);
        }
      }),
    );
  }
  return result.future;
}
