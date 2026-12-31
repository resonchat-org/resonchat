// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';

class TestCall extends CallSession {
  TestCall(String accountId)
    : super(
        StoredAccount(
          id: accountId,
          config: const XmppConfig('a@example.org', '', null),
        ),
        'b@example.org',
        'b@example.org',
        '123',
        true,
      );
  final pending = Completer<void>();
  int releases = 0;
  Completer<void>? releasing;
  @override
  Future<void> answer() async {
    await pending.future;
    check();
    update(CallState.connected);
  }

  @override
  Future<void> mute(bool muted) async {
    hardwareMuted = muted;
  }

  bool hardwareMuted = false;
  @override
  Future<void> release(bool signal) async {
    releases++;
    await releasing?.future;
  }
}
