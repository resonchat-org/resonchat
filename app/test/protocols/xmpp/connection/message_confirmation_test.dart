// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/message_confirmation.dart';
import 'package:resonchat/protocols/xmpp/connection/stream_management_store.dart';

class _Attributes implements XmppManagerAttributes {
  _Attributes(this.sendEvent);

  @override
  final void Function(XmppEvent) sendEvent;

  @override
  void Function(XMLNode) get sendNonza => (_) {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final stanza = Stanza.message(id: 'out', to: 'peer@example.org');
  StanzaHandlerData data() =>
      StanzaHandlerData(false, false, stanza, TypedMap());

  test(
    'enqueue is not a socket write and SM requires a matching server ack',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final sm = DriftStreamManagementManager(db);
      final tracker = MessageConfirmation(sm.isStreamManagementEnabled);
      sm.register(_Attributes(tracker.onXmppEvent));
      await sm.onXmppEvent(StreamManagementEnabledEvent(resource: 'desktop'));
      final completed = <String>[];
      final sent = tracker.send('out', () async {}).then(completed.add);
      await Future<void>.delayed(Duration.zero);
      expect(completed, isEmpty);
      await sm.getOutgoingPostStanzaHandlers().single.callback(stanza, data());
      await tracker.getOutgoingPostStanzaHandlers().single.callback(
        stanza,
        data(),
      );
      final ack = sm
          .getNonzaHandlers()
          .singleWhere((handler) => handler.nonzaTag == 'a')
          .callback;
      await ack(StreamManagementAckNonza(0));
      expect(completed, isEmpty);
      await ack(StreamManagementAckNonza(1));
      await sent;
      expect(completed, ['out']);
    },
  );

  test(
    'without SM only the matching socket write completes the send',
    () async {
      final tracker = MessageConfirmation(() => false);
      final post = tracker.getOutgoingPostStanzaHandlers().single.callback;
      final sent = tracker.send('out', () async {});
      await post(Stanza.message(id: 'other'), data());
      await expectLater(tracker.send('out', () async {}), throwsStateError);
      await post(stanza, data());
      expect(await sent, 'out');
    },
  );

  test(
    'recoverable disconnect and resume failure keep pending callers alive',
    () async {
      final tracker = MessageConfirmation(() => true);
      final cancelled = expectLater(
        tracker.send('out', () async {}),
        throwsStateError,
      );
      await tracker.onXmppEvent(StanzaSendingCancelledEvent(data()));
      await cancelled;
      final pending = tracker.send('out', () async {});
      await tracker.onXmppEvent(
        ConnectionStateChangedEvent(
          XmppConnectionState.notConnected,
          XmppConnectionState.connected,
        ),
      );
      await tracker.onXmppEvent(StreamResumeFailedEvent());
      // The stream attempt is over, but the send was handed off and has not
      // been terminally rejected. It must not turn into a failure here.
      await tracker.onXmppEvent(StanzaAckedEvent(stanza));
      expect(await pending, 'out');
    },
  );

  test(
    'explicit abandonment and non-recoverable errors release pending callers',
    () async {
      final tracker = MessageConfirmation(() => true);
      final abandoned = expectLater(
        tracker.send('out', () async {}),
        throwsStateError,
      );
      tracker.interrupt();
      await abandoned;
      final nonRecoverable = expectLater(
        tracker.send('out', () async {}),
        throwsStateError,
      );
      await tracker.onXmppEvent(NonRecoverableErrorEvent(TimeoutError()));
      await nonRecoverable;
      final transportError = expectLater(
        tracker.send('out', () async {}),
        throwsStateError,
      );
      await tracker.onXmppEvent(
        ConnectionStateChangedEvent(
          XmppConnectionState.error,
          XmppConnectionState.connected,
        ),
      );
      await transportError;
      // A later ACK must not resurrect a terminated caller.
      await tracker.onXmppEvent(StanzaAckedEvent(stanza));
      expect(
        await tracker.send(
          'out',
          () => tracker.onXmppEvent(StanzaAckedEvent(stanza)),
        ),
        'out',
      );
    },
  );

  test(
    'ownership survives recoverable loss until explicit abandonment',
    () async {
      final tracker = MessageConfirmation(() => true);
      final pending = expectLater(
        tracker.send('out', () async {}),
        throwsStateError,
      );
      await tracker.onXmppEvent(
        ConnectionStateChangedEvent(
          XmppConnectionState.notConnected,
          XmppConnectionState.connected,
        ),
      );
      await tracker.onXmppEvent(StreamResumeFailedEvent());
      // Neither event is abandonment: the stream may still resume.
      tracker.interrupt();
      await pending;
    },
  );
}
