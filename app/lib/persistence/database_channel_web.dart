// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:js_interop';

import 'package:stream_channel/stream_channel.dart';
import 'package:web/web.dart' as web;

/// Drift's serialized protocol uses lists, typed bytes and primitive values.
/// A null frame signals shutdown after the server has closed its filesystem.
StreamChannel<Object?> databaseChannel(web.MessagePort port) {
  final channel = StreamChannelController<Object?>();
  port.onmessageerror = ((web.Event _) {
    channel.local.sink.close();
  }).toJS;
  port.onmessage = ((web.MessageEvent event) {
    final data = event.data;
    if (data == null) {
      channel.local.sink.close();
    } else {
      channel.local.sink.add(data.dartify());
    }
  }).toJS;
  channel.local.stream.listen(
    (message) => port.postMessage(message.jsify()),
    onDone: () {
      port.postMessage(null);
      port.close();
    },
  );
  return channel.foreign;
}
