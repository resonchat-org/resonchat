// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// MessageEvent → InboundMessage. Pure mapping; no connection or DB.

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/chat/peertrans.dart';
import 'package:resonchat/protocols/xmpp/chat/stanza_id.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_inbound.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/forward_info.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/inbound/reaction_update.dart';
import 'package:resonchat/protocols/xmpp/inbound/reply_info.dart';
import 'package:resonchat/protocols/xmpp/media/aesgcm_url.dart';

({String url, String mime, String name}) _attachment(
  MessageEvent event,
  String body,
) {
  final sfs = event.get<StatelessFileSharingData>();
  final sfsUrl = sfs?.getFirstUrlSource()?.url.trim() ?? '';
  if (sfsUrl.isNotEmpty && AesGcmUrl.looksLikeFileUrl(sfsUrl)) {
    return (
      url: AesGcmUrl.primaryUrl(sfsUrl),
      mime: sfs?.metadata.mediaType?.trim() ?? '',
      name: sfs?.metadata.name?.trim() ?? '',
    );
  }
  final oob = event.get<OOBData>()?.url?.trim() ?? '';
  if (AesGcmUrl.looksLikeFileUrl(oob)) {
    return (
      url: AesGcmUrl.primaryUrl(oob),
      mime: 'application/octet-stream',
      name: '',
    );
  }
  return (
    url: AesGcmUrl.looksLikeFileUrl(body) ? AesGcmUrl.primaryUrl(body) : '',
    mime: '',
    name: '',
  );
}

/// Builds [InboundMessage] from a [MessageEvent], or null when the event
/// should not become a stored inbound (typing-only, spoofed moderation, etc.).
///
/// Side effects that belong on the connection (receipts, typing stream) are
/// not performed here — the caller handles those before/after mapping.
InboundMessage? inboundFromMessageEvent(
  MessageEvent event, {
  required Map<String, bool> roomStableIds,
}) {
  final error = event.encryptionError;
  final isCarbon = event.get<CarbonsData>()?.isCarbon ?? false;
  if (isCarbon && error != null) {
    return null;
  }

  final mam = event.get<MAMData>();
  final chatState = event.get<ChatState>();
  final eme = event.get<ExplicitEncryptionType>();
  final foreign = Track.isForeignEncryption(eme);
  final reactionData = event.get<MessageReactionsData>();
  final stable = event.get<StableIdData>();
  final replyData = event.get<ReplyData>();
  final threadData = event.get<ThreadData>();
  final forwardData = event.get<UserForwardedData>();
  final forward = ForwardInfo.fromUserForwarded(forwardData);
  final retraction = event.get<MessageRetractionData>();
  final moderation = event.get<MessageModerationData>();
  if (moderation?.spoofed ?? false) return null;
  final correction = event.get<LastMessageCorrectionData>();
  final peerTrans = event.get<PeerTransData>();
  var body = error != null
      ? ''
      : (reactionData != null
            ? ''
            : (event.get<MessageBodyData>()?.body ?? ''));
  final attachment = _attachment(event, body);
  var mediaUrl = attachment.url;
  var mediaMime = attachment.mime;
  var mediaName = attachment.name;
  final sticker = error == null ? event.get<InboundStickerData>() : null;
  if (sticker != null) {
    final item = sticker.parsed.item;
    final desc = item?.description.trim() ?? '';
    if (desc.isNotEmpty) body = desc;
    if (item != null) {
      for (final raw in item.sources) {
        final source = raw.trim();
        final lower = source.toLowerCase();
        if (lower.startsWith('https://') || lower.startsWith('http://')) {
          mediaUrl = source;
          break;
        }
      }
      mediaMime = item.mediaType;
    }
    mediaName = stickerMessageMetaForItem(
      item ??
          eventStickerFallbackItem(
            desc: desc,
            mediaType: item?.mediaType ?? '',
          ),
      packUri: sticker.parsed.packUri ?? '',
    ).encode();
  }
  final hasContent =
      body.isNotEmpty ||
      mediaUrl.isNotEmpty ||
      sticker != null ||
      forward != null ||
      error != null ||
      reactionData != null ||
      retraction != null ||
      (moderation != null && moderation.spoofed == false) ||
      correction != null ||
      peerTrans != null;
  if (chatState != null && !hasContent) {
    return null;
  }
  if (!hasContent) return null;

  final tombstone =
      (retraction?.tombstone ?? false) || (moderation?.tombstone ?? false);
  final retractId = tombstone
      ? null
      : () {
          final fromRetract = retraction?.id;
          if (fromRetract != null && fromRetract.isNotEmpty) {
            return fromRetract;
          }
          final fromModeration = moderation?.stanzaId;
          if (fromModeration != null && fromModeration.isNotEmpty) {
            return fromModeration;
          }
          return null;
        }();
  final moderationReason = moderation?.reason?.trim();
  final isRoomMessage = event.type == 'groupchat';
  final roomBare = event.from.toBare().toString();
  if (mam != null &&
      isRoomMessage &&
      groupchatOnAccountArchive(
        archiveBare: mam.delay.from.toBare().toString(),
        roomBare: roomBare,
      )) {
    return null;
  }
  final roomStanzaId = isRoomMessage
      ? roomServerMessageId(
          mucArchive: mam != null,
          archiveResultId: mam?.archiveId,
          trustStanzaId: roomStableIds[roomBare.toLowerCase()] ?? false,
          stanzaIds: stable?.stanzaIds ?? const [],
          roomBare: roomBare,
        )
      : null;

  // Wire body may include a `> `-prefixed quote fallback. Strip it for the
  // stored row; the quote itself goes on [ReplyInfo.body] → replyBody.
  final wireBody = body.isNotEmpty ? body : mediaUrl;
  final reply = replyData == null
      ? null
      : ReplyInfo.from(
          replyData,
          event.get<MessageBodyData>()?.body ?? wireBody,
        );
  final displayBody = tombstone
      ? ''
      : (replyData != null ? stripFallback(replyData, wireBody) : wireBody);

  // A sender-supplied delay must not pin the conversation in the future.
  final stamp = mam?.delay.timestamp ?? event.get<DelayedMessage>()?.timestamp;
  final now = DateTime.now();
  return InboundMessage(
    from: event.from,
    to: event.to,
    type: event.type,
    body: displayBody,
    stanzaId: event.id,
    encryptionError: error,
    isCarbonCopy: isCarbon,
    fromArchive: mam != null,
    archiveTimestamp: stamp != null && stamp.isAfter(now) ? now : stamp,
    archiveId: mam?.archiveId,
    markable: event.get<MarkableData>()?.isMarkable ?? false,
    track: foreign ? null : Track.fromEme(eme),
    originId: stable?.originId,
    retracts: retractId,
    retractionTombstone: tombstone,
    retractedStamp: retraction?.stamp,
    moderatedBy: (moderation?.nick?.isNotEmpty ?? false)
        ? moderation!.nick
        : null,
    moderationReason: (moderationReason == null || moderationReason.isEmpty)
        ? null
        : moderationReason,
    roomStanzaId: roomStanzaId,
    corrects: correction?.id,
    mediaUrl: tombstone ? '' : mediaUrl,
    mediaMime: tombstone ? '' : mediaMime,
    mediaName: tombstone ? '' : mediaName,
    translations: tombstone
        ? const []
        : [
            for (final t
                in event.get<LangTransData>()?.translations ??
                    const <LanguageTranslation>[])
              if (t.text.trim().isNotEmpty)
                InboundTranslation(
                  lang: t.destinationLang,
                  text: t.text,
                  sourceLang: t.sourceLang ?? '',
                  engine: t.engine ?? '',
                ),
          ],
    reply: reply,
    thread: tombstone ? null : threadData,
    forward: tombstone ? null : forward,
    peerTrans: tombstone ? null : peerTrans,
    reactions: reactionData == null
        ? null
        : ReactionUpdate(
            targetId: reactionData.messageId,
            reactor: event.type == 'groupchat' && event.from.resource.isNotEmpty
                ? event.from.resource
                : event.from.toBare().toString(),
            emojis: reactionData.emojis,
          ),
  );
}

/// Whether [event] carries enough content that a delivery receipt should fire.
bool messageEventHasContent(MessageEvent event) {
  final error = event.encryptionError;
  final reactionData = event.get<MessageReactionsData>();
  final retraction = event.get<MessageRetractionData>();
  final moderation = event.get<MessageModerationData>();
  final correction = event.get<LastMessageCorrectionData>();
  final forward = ForwardInfo.fromUserForwarded(event.get<UserForwardedData>());
  final body = error != null
      ? ''
      : (reactionData != null
            ? ''
            : (event.get<MessageBodyData>()?.body ?? ''));
  return body.isNotEmpty ||
      _attachment(event, body).url.isNotEmpty ||
      event.get<InboundStickerData>() != null ||
      forward != null ||
      error != null ||
      reactionData != null ||
      retraction != null ||
      (moderation != null && moderation.spoofed == false) ||
      correction != null;
}
