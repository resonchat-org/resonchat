// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:moxxmpp/moxxmpp.dart';

/// A non-awaitable moxxmpp send only enqueues the stanza. Complete the
/// caller on server acknowledgement, or on socket write for streams without SM.
///
/// A recoverable connection loss is not a terminal send result: the row stays
/// in the "handed to stream, unconfirmed" state until the connection is
/// abandoned or a later stream attempt acknowledges it. Explicit cancellation,
/// non-recoverable errors and [interrupt] (used when the owner connection is
/// discarded) release pending callers.
class MessageConfirmation extends XmppManagerBase {
  MessageConfirmation(this._hasStreamManagement) : super(managerId);

  static const managerId = 'org.resonchat.message_confirmation';
  final bool Function() _hasStreamManagement;
  final _pending = <String, Completer<bool>>{};

  @override
  Future<bool> isSupported() async => true;

  Future<String> send(String id, Future<void> Function() enqueue) async {
    if (_pending.containsKey(id)) throw StateError('Duplicate pending message');
    final result = _pending[id] = Completer<bool>();
    try {
      await enqueue();
      if (!await result.future) throw StateError('Message send interrupted');
      return id;
    } finally {
      _pending.remove(id);
    }
  }

  void _finish(Stanza stanza, bool sent) {
    if (stanza.tag != 'message') return;
    final result = _pending[stanza.id];
    if (result != null && !result.isCompleted) result.complete(sent);
  }

  void interrupt() {
    for (final result in _pending.values) {
      if (!result.isCompleted) result.complete(false);
    }
  }

  @override
  List<StanzaHandler> getOutgoingPostStanzaHandlers() => [
    StanzaHandler(
      stanzaTag: 'message',
      callback: (stanza, state) async {
        if (!_hasStreamManagement()) _finish(stanza, true);
        return state;
      },
    ),
  ];

  @override
  Future<void> onXmppEvent(XmppEvent event) async {
    if (event is StanzaAckedEvent) {
      _finish(event.stanza, true);
    } else if (event is StanzaSendingCancelledEvent) {
      _finish(event.data.stanza, false);
    } else if (event is ConnectionStateChangedEvent &&
        event.state == XmppConnectionState.error) {
      // Terminal transport state; no later ACK can arrive for this attempt.
      interrupt();
    } else if (event is NonRecoverableErrorEvent) {
      // No future stream will ACK these stanzas.
      interrupt();
    }
  }
}
