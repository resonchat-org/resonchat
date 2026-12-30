// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Two forwarding modes:
//
//   1. **Resend** (multi-select): a new message on the destination track —
//      quoted / attributed body, or a preformatted transcript. Same as before
//      XEP-0297. Encrypted chats stay on their track.
//
//   2. **XEP-0297** (long-press one message): plaintext `<forwarded/>` only.
//      Ciphertext must not be wrapped (wrong keys + leaks original peers).

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/batch_pacer.dart';
import 'package:resonchat/protocols/xmpp/chat/replies.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

/// Why a forward could not be sent.
enum ForwardRefusal {
  /// Nothing was selected to forward.
  nothingSelected,

  /// XEP-0297 path: at least one selected message is not plaintext.
  notPlaintext,

  /// The destination conversation rejected the send.
  trackBlocked,

  /// A confirmed send could not be saved locally. Never resend it automatically.
  storageFailed,
}

/// The outcome of one forward (resend or XEP-0297).
class ForwardOutcome {
  const ForwardOutcome({this.sent = const [], this.refused});

  final List<SentForward> sent;
  final ForwardRefusal? refused;

  int get forwarded => sent.length;
  bool get ok => refused == null;
}

typedef StoreForward = Future<void> Function(SentForward message);

// The user can block a recipient or reconnect between paced sends.
void _checkDestination(XmppService xmpp, JID to, int epoch) {
  if (xmpp.connectionEpoch != epoch ||
      xmpp.state != ConnectionStatus.connected ||
      xmpp.blockedJids.contains(to.toBare().toString())) {
    throw StateError('Forward destination no longer available');
  }
}

/// Stop on refusal or transport failure and retain all confirmed messages.
Future<ForwardOutcome> _forwardBatch<T>(
  List<T> items,
  StoreForward? store,
  Future<SentForward?> Function(T) send,
) async {
  if (items.isEmpty) {
    return const ForwardOutcome(refused: ForwardRefusal.nothingSelected);
  }
  final sent = <SentForward>[];
  final pacing = BatchPacer();
  for (final item in items) {
    final SentForward? message;
    try {
      await pacing.beforeNext();
      message = await send(item);
    } on Exception {
      break;
    } on StateError {
      // The connection may have closed since the previous send.
      break;
    }
    if (message == null) break;
    sent.add(message);
    // Persist before the next send so early receipts can find their row.
    try {
      await store?.call(message);
    } catch (_) {
      return ForwardOutcome(sent: sent, refused: ForwardRefusal.storageFailed);
    }
  }
  return ForwardOutcome(
    sent: sent,
    refused: sent.length == items.length ? null : ForwardRefusal.trackBlocked,
  );
}

// --- Resend (multi-select) ---------------------------------------------------

/// One message chosen for resend-style forwarding.
class ForwardItem {
  const ForwardItem({
    required this.body,
    required this.chatJid,
    this.preformatted = false,
  });

  /// The text to forward.
  ///
  /// When [preformatted] is false: the stored body (no nested quote of a quote).
  /// When true: a full transcript (headers + `> ` lines), sent as the message
  /// body without wrapping again.
  final String body;

  /// Where it came from, named in the attribution so the recipient knows it is
  /// second-hand. Unused when [preformatted].
  final String chatJid;

  /// [body] is already the wire text; do not add attribution / extra quoting.
  final bool preformatted;
}

/// The text to put on the wire as the attribution.
String forwardAttribution(String originJid) => 'Forwarded from $originJid';

/// Builds the body that actually goes on the wire for one [item].
String forwardWireBody(ForwardItem item) {
  if (item.preformatted) return item.body;
  // Attribution after the quote (same shape as a reply fallback): readers see
  // the quoted content first, then the label. A forward has no reply target,
  // so include the quotation directly in the body.
  return buildReplyFallback(
    item.body,
    forwardAttribution(item.chatJid),
  ).wireBody;
}

/// Sends one message of a resend forward. Injected for tests.
typedef ForwardSender = Future<SendOutcome> Function(
  String wireBody,
  Track track,
);

/// Runs the resend forward loop.
Future<ForwardOutcome> runForward({
  required List<ForwardItem> items,
  required Track track,
  required ForwardSender send,
  StoreForward? store,
}) => _forwardBatch(items, store, (item) async {
  final wire = forwardWireBody(item);
  final outcome = await send(wire, track);
  final id = outcome.stanzaId;
  return id == null
      ? null
      : SentForward(stanzaId: id, body: wire, track: outcome.track);
});

/// Forwards [items] into the conversation with [toJid] as new messages.
Future<ForwardOutcome> forwardMessages(
  XmppService xmpp, {
  required JID toJid,
  required StoreForward store,
  required List<ForwardItem> items,
  required Track track,
  String messageType = 'chat',
  ReviewTrustFn? review,
}) {
  final epoch = xmpp.connectionEpoch;
  return runForward(
    store: store,
    items: items,
    track: track,
    send: (wireBody, t) {
      _checkDestination(xmpp, toJid, epoch);
      return xmpp.sendOnTrack(
        toJid,
        wireBody,
        track: t,
        messageType: messageType,
        onTrustRequired: review,
      );
    },
  );
}

// --- XEP-0297 (long-press) ---------------------------------------------------

/// A confirmed message and its optional XEP-0297 attribution.
class SentForward {
  const SentForward({
    required this.stanzaId,
    required this.body,
    required this.track,
    this.forwardFromJid = '',
    this.forwardAuthor = '',
    this.forwardBody = '',
    this.forwardOriginId = '',
    this.forwardStamp,
  });

  final String stanzaId;
  final String body;
  final Track track;
  final String forwardFromJid;
  final String forwardAuthor;
  final String forwardBody;
  final String forwardOriginId;
  final DateTime? forwardStamp;
}

/// One plaintext message chosen for XEP-0297 `<forwarded/>`.
class StanzaForwardItem {
  const StanzaForwardItem({
    required this.body,
    required this.originChatJid,
    required this.author,
    this.messageType = 'chat',
    this.originId,
    this.fromFull,
    this.toFull,
    this.receivedAt,
    this.plaintext = true,
  });

  final String body;
  final String originChatJid;
  final String author;
  final String messageType;
  final String? originId;
  final String? fromFull;
  final String? toFull;
  final DateTime? receivedAt;
  final bool plaintext;
}

/// Bare JID to open when the user taps a forward card.
String forwardOriginJid({
  required String? from,
  required String? type,
  String fallback = '',
}) {
  if (from == null || from.isEmpty) return fallback;
  final jid = JID.fromString(from);
  return jid.toBare().toString();
}

/// Returns a refusal before any XEP-0297 send, or null when [items] may go out.
ForwardRefusal? refuseStanzaForward(List<StanzaForwardItem> items) {
  if (items.isEmpty) return ForwardRefusal.nothingSelected;
  for (final item in items) {
    if (!item.plaintext || item.body.trim().isEmpty) {
      return ForwardRefusal.notPlaintext;
    }
  }
  return null;
}

/// Builds the inner stanza snapshot for one [item].
Stanza stanzaForwardInner(StanzaForwardItem item) {
  final from =
      item.fromFull ??
      (item.messageType == 'groupchat'
          ? '${item.originChatJid}/${item.author}'
          : item.author);
  return Stanza.message(
    from: from,
    to: item.toFull,
    id: item.originId,
    type: item.messageType,
    children: [MessageBodyData(item.body).toXML()],
  );
}

/// Sends one XEP-0297 forward. Injected so the loop can be tested without a
/// live connection.
typedef PlaintextForwardSender = Future<String?> Function({
  required Stanza original,
  required DateTime? receivedAt,
  required String outerBody,
});

/// Runs the XEP-0297 forward loop with an injected [send].
Future<ForwardOutcome> runPlaintextForward({
  required List<StanzaForwardItem> items,
  required PlaintextForwardSender send,
  StoreForward? store,
  String outerBody = '',
}) async {
  final refusal = refuseStanzaForward(items);
  if (refusal != null) {
    return ForwardOutcome(refused: refusal);
  }

  return _forwardBatch(items, store, (item) async {
    final original = stanzaForwardInner(item);
    final stanzaId = await send(
      original: original,
      receivedAt: item.receivedAt,
      outerBody: outerBody,
    );
    if (stanzaId == null) return null;
    return SentForward(
      stanzaId: stanzaId,
      body: outerBody,
      track: Track.none,
      forwardFromJid: forwardOriginJid(
        from: original.from,
        type: item.messageType,
        fallback: item.originChatJid,
      ),
      forwardAuthor: item.author,
      forwardBody: item.body,
      forwardOriginId: item.messageType == 'groupchat'
          ? (item.originId?.trim() ?? '')
          : '',
      forwardStamp: item.receivedAt,
    );
  });
}

/// Sends [items] as plaintext XEP-0297 forwards to [toJid].
Future<ForwardOutcome> forwardStanzaMessages(
  XmppService xmpp, {
  required JID toJid,
  required StoreForward store,
  required List<StanzaForwardItem> items,
  String messageType = 'chat',
  String outerBody = '',
}) {
  final epoch = xmpp.connectionEpoch;
  return runPlaintextForward(
    store: store,
    items: items,
    outerBody: outerBody,
    send: ({required original, required receivedAt, required outerBody}) {
      _checkDestination(xmpp, toJid, epoch);
      return xmpp.sendPlaintextForward(
        toJid,
        original: original,
        receivedAt: receivedAt,
        messageType: messageType,
        outerBody: outerBody,
      );
    },
  );
}
