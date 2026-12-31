// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/connection/mam_discovery.dart';

void main() {
  final account = JID.fromString('me@example.org/phone');
  final accountBare = JID.fromString('me@example.org');
  final server = JID.fromString('example.org');

  test('account bare JID advertisement enables the archive', () async {
    final probes = <(JID, String)>[];
    final available = await discoverAccountMam(
      account: account,
      server: server,
      timeout: const Duration(seconds: 1),
      supportsFeature: (entity, feature) async {
        probes.add((entity, feature));
        return entity == accountBare && feature == mamXmlns;
      },
    );
    expect(available, isTrue);
    expect(probes.map((p) => p.$1), containsAll([accountBare, server]));
    expect(probes.map((p) => p.$2), everyElement(mamXmlns));
  });

  test(
    'server domain advertisement remains a compatibility fallback',
    () async {
      final probes = <(JID, String)>[];
      final available = await discoverAccountMam(
        account: account,
        server: server,
        timeout: const Duration(seconds: 1),
        supportsFeature: (entity, feature) async {
          probes.add((entity, feature));
          return entity == server && feature == mamXmlns;
        },
      );
      expect(available, isTrue);
      expect(probes.map((p) => p.$1), containsAll([accountBare, server]));
    },
  );

  test('only explicit MAM counts, never msgoffline', () async {
    final features = <String>{};
    final available = await discoverAccountMam(
      account: account,
      server: server,
      timeout: const Duration(seconds: 1),
      supportsFeature: (entity, feature) async {
        features.add(feature);
        return feature == 'urn:xmpp:msgoffline';
      },
    );
    expect(available, isFalse);
    expect(features, {mamXmlns});
  });

  test('a failed probe does not mask another explicit advertisement', () async {
    for (final failing in [accountBare, server]) {
      final available = await discoverAccountMam(
        account: account,
        server: server,
        timeout: const Duration(seconds: 1),
        supportsFeature: (entity, feature) async {
          if (entity == failing) throw StateError('disco failed');
          return feature == mamXmlns;
        },
      );
      expect(available, isTrue, reason: failing.toString());
    }
  });

  test('failed probes report unavailable', () async {
    final available = await discoverAccountMam(
      account: account,
      server: server,
      timeout: const Duration(seconds: 1),
      supportsFeature: (entity, feature) async =>
          throw StateError('disco failed'),
    );
    expect(available, isFalse);
  });

  test('a silent probe does not mask a quick advertisement', () async {
    final silent = Completer<bool>();
    final available = await discoverAccountMam(
      account: account,
      server: server,
      timeout: const Duration(milliseconds: 200),
      supportsFeature: (entity, feature) async {
        if (entity == accountBare) return silent.future;
        return true;
      },
    );
    expect(available, isTrue);
  });

  test('silent probes are bounded and report unavailable', () async {
    final silent = Completer<bool>();
    final watch = Stopwatch()..start();
    final available = await discoverAccountMam(
      account: account,
      server: server,
      timeout: const Duration(milliseconds: 50),
      supportsFeature: (entity, feature) => silent.future,
    );
    expect(available, isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });
}
