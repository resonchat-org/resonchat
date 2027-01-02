// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// MessageEvent → InboundMessage. Pure mapping; no connection or DB.

import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_dart/omemo_dart.dart' as axolotl;

import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans.dart';
import 'package:resonchat/protocols/xmpp/chat/stanza_id.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_incoming.dart'
    show PqDecryptedData, PqDecryptFailure;
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/forward_info.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/inbound/reaction_update.dart';
import 'package:resonchat/protocols/xmpp/inbound/reply_info.dart';
import 'package:resonchat/protocols/xmpp/media/aesgcm_url.dart';
import 'package:resonchat/protocols/xmpp/muc/room_membership.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_inbound.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';

({String url, String mime, String name}) _attachment(
  TypedMap<StanzaHandlerExtension>? payload,
  String body,
) {
  final sfs = payload?.get<StatelessFileSharingData>();
  final sfsUrl = sfs?.getFirstUrlSource()?.url.trim() ?? '';
  if (sfsUrl.isNotEmpty && AesGcmUrl.looksLikeFileUrl(sfsUrl)) {
    return (
      url: AesGcmUrl.primaryUrl(sfsUrl),
      mime: sfs?.metadata.mediaType?.trim() ?? '',
      name: sfs?.metadata.name?.trim() ?? '',
    );
  }
  final oob = payload?.get<OOBData>()?.url?.trim() ?? '';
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
  RoomMembership? membership,
  ArchivePurpose archivePurpose = ArchivePurpose.history,
}) {
  final eme = event.get<ExplicitEncryptionType>();
  // The decryptor knows the envelope even if the sender omitted EME.
  final opened = switch ((event.encrypted, event.encryptionError)) {
    (true, null) when event.get<OmemoData>() != null => Track.omemo,
    (true, null) when event.get<PqDecryptedData>() != null => Track.pqOmemo,
    _ => null,
  };
  final track = switch (event.encryptionError) {
    PqDecryptFailure() => Track.pqOmemo,
    OmemoError() || axolotl.OmemoError() => Track.omemo,
    _ => opened ?? Track.fromEme(eme),
  };
  final error = event.encryptionError ?? (track == null ? eme : null);
  final carbon = event.get<CarbonsData>();
  final isCarbon = carbon?.isCarbon ?? false;
  final direction = isCarbon ? carbon?.direction : null;
  if (isCarbon && direction == null) return null;
  // A sent copy may have been encrypted only for the peer. A received copy
  // instead represents real incoming content and can be repaired later.
  if (direction == CarbonDirection.sent && error != null) return null;

  final mam = event.get<MAMData>();
  if (mam != null && isCarbon) return null;
  final stable = event.get<StableIdData>();
  // Keep envelope IDs for deduplication. A failed payload cannot edit,
  // retract or supply fallback content for another message.
  final payload = error == null ? event.extensions : null;
  final reactionData = payload?.get<MessageReactionsData>();
  final replyData = payload?.get<ReplyData>();
  final threadData = payload?.get<ThreadData>();
  final forwardData = payload?.get<UserForwardedData>();
  final forward = ForwardInfo.fromUserForwarded(forwardData);
  final retraction = payload?.get<MessageRetractionData>();
  final moderation = payload?.get<MessageModerationData>();
  if (moderation?.spoofed ?? false) return null;
  final correction = payload?.get<LastMessageCorrectionData>();
  final peerTrans = payload?.get<PeerTransData>();
  final rawBody = payload?.get<MessageBodyData>()?.body;
  var body = reactionData == null ? rawBody ?? '' : '';
  final attachment = _attachment(payload, body);
  var mediaUrl = attachment.url;
  var mediaMime = attachment.mime;
  var mediaName = attachment.name;
  final sticker = payload?.get<InboundStickerData>();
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
      : ReplyInfo.from(replyData, rawBody ?? wireBody);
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
    privateIdentity: event.type == 'chat' && event.from.isFull()
        ? membership?.privateIdentity(
                roomBare,
                stamp == null && !isCarbon
                    ? event.get<MucPrivateMessageData>()?.sender
                    : null,
                occupantId: event.get<OccupantIdData>()?.id,
              ) ??
              ''
        : '',
    body: displayBody,
    stanzaId: event.id,
    encryptionError: error,
    decrypted: opened != null,
    decryptedSender: switch (opened) {
      Track.omemo => event.get<OmemoData>()?.sender,
      Track.pqOmemo => event.get<PqDecryptedData>()?.sender,
      _ => null,
    },
    authenticated: event.get<PqDecryptedData>() != null,
    carbonDirection: direction,
    archivePurpose: mam == null ? null : archivePurpose,
    archiveQueryId: mam?.queryId,
    archiveTimestamp: stamp != null && stamp.isAfter(now) ? now : stamp,
    archiveId: mam?.archiveId,
    markable: event.get<MarkableData>()?.isMarkable ?? false,
    track: track,
    originId: stable?.originId,
    retracts: retractId,
    retractionTombstone: tombstone,
    retractedStamp: retraction?.stamp,
    moderated: moderation != null && !moderation.spoofed,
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
                in payload?.get<LangTransData>()?.translations ??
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
