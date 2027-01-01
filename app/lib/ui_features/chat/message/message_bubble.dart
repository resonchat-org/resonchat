// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chat bubble translated from Telegram for Android's `ChatMessageCell`
// (GPL-2.0-or-later): rounded body with a corner tail, timestamp sitting
// on the same baseline as the text, and read receipts. Colours come from
// the theme.

import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/link_preview.dart';
import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/location/location_preview.dart';
import 'package:resonchat/ui_features/chat/media/media_attachment.dart';
import 'package:resonchat/ui_features/chat/message/link_preview_card.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';
import 'package:resonchat/ui_features/chat/message/message_details.dart';
import 'package:resonchat/ui_features/chat/message/message_security.dart';
import 'package:resonchat/ui_features/chat/message/quoted_transcript.dart';
import 'package:resonchat/ui_features/chat/message/read_ring.dart';
import 'package:resonchat/ui_features/chat/message/reply_quote.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_message_view.dart';
import 'package:resonchat/ui_features/chat/timeline/transcript_notice.dart';

final _webLink = RegExp('https?://', caseSensitive: false);

enum BubbleSide { incoming, outgoing }

/// File names and transport URLs duplicate the attachment. Preserve any
/// caption following a URL on the first line.
String _attachmentCaption(ChatMessage message, String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return '';
  final url = message.mediaUrl.trim();
  if (url.isNotEmpty) {
    final end = trimmed.indexOf('\n');
    if (trimmed == url) return '';
    if (end >= 0 && trimmed.substring(0, end).trim() == url) {
      return trimmed.substring(end + 1).trim();
    }
  }
  if (trimmed == message.mediaName.trim() ||
      trimmed == message.attachmentName) {
    return '';
  }
  return text;
}

/// Paints a rounded rectangle whose one corner is squared off, forming the
/// tail that points at the sender.
class _BubblePainter extends CustomPainter {
  _BubblePainter({
    required this.color,
    required this.side,
    required this.tail,
    required this.style,
  });

  final Color color;
  final BubbleSide side;
  final double tail;
  final BubbleStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final mine = side == BubbleSide.outgoing;
    // Rounded bubbles are Telegram's tail-free capsule; square is the flat
    // system row. Only the asymmetric style borrows the pointed corner.
    final tailSize = style == BubbleStyle.asymmetric ? tail : 0.0;
    final radii = bubbleRadii(style, mine);

    final path = Path();
    if (tailSize <= 0) {
      path.addRRect(
        RRect.fromRectAndCorners(
          Offset.zero & size,
          topLeft: radii.topLeft,
          topRight: radii.topRight,
          bottomLeft: radii.bottomLeft,
          bottomRight: radii.bottomRight,
        ),
      );
      canvas.drawPath(path, Paint()..color = color);
      return;
    }
    if (mine) {
      // Tail at bottom-right. The two corners on the right take the "rounded"
      // radius and the two on the left the "square" one, so the pointed corner
      // is the one nearest the other party.
      final rt = radii.topRight.x;
      final lt = radii.topLeft.x;
      path
        ..moveTo(lt, 0)
        ..lineTo(size.width - rt, 0)
        ..arcToPoint(Offset(size.width, rt), radius: Radius.circular(rt))
        ..lineTo(size.width, size.height - tailSize)
        ..lineTo(size.width - tailSize, size.height)
        ..lineTo(radii.bottomLeft.x, size.height)
        ..arcToPoint(
          Offset(0, size.height - radii.bottomLeft.x),
          radius: Radius.circular(radii.bottomLeft.x),
        )
        ..lineTo(0, lt)
        ..arcToPoint(Offset(lt, 0), radius: Radius.circular(lt))
        ..close();
    } else {
      // Mirror of the outgoing path: tail at bottom-left.
      final rt = radii.topRight.x;
      final lt = radii.topLeft.x;
      final br = radii.bottomRight.x;
      path
        ..moveTo(lt, 0)
        ..lineTo(size.width - rt, 0)
        ..arcToPoint(Offset(size.width, rt), radius: Radius.circular(rt))
        ..lineTo(size.width, size.height - br)
        ..arcToPoint(
          Offset(size.width - br, size.height),
          radius: Radius.circular(br),
        )
        ..lineTo(tailSize, size.height)
        ..lineTo(0, size.height - tailSize)
        ..lineTo(0, lt)
        ..arcToPoint(Offset(lt, 0), radius: Radius.circular(lt))
        ..close();
    }

    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_BubblePainter old) =>
      old.color != color ||
      old.side != side ||
      old.tail != tail ||
      old.style != style;
}

/// One message row: optional sender name (group chats), the bubble, and
/// the delivery/receipt ticks.
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.text,
    required this.time,
    required this.side,
    this.senderName,
    this.senderColor,
    this.sendStatus = MessageSendStatus.received,
    this.encMode = const MessageSecurity.plaintext(),
    this.reactions = const [],
    this.retracted = false,
    this.edited = false,
    this.selected = false,
    this.selectionMode = false,
    this.bubbleStyle = BubbleStyle.rounded,
    this.mine = false,
    this.readFraction,
    this.onReadRing,
    this.threadIdenticon,
    this.replyTo = '',
    this.replyBody = '',
    this.replyAuthor = '',
    this.onReplyTap,
    this.forwardFromJid = '',
    this.forwardAuthor = '',
    this.forwardBody = '',
    this.onForwardTap,
    this.highlighted = false,
    this.message,
    this.chatKey,
    this.mentionsMe = false,
    this.highlightNicks = const [],
    this.translation,
    this.translating = false,
    this.onReact,
    this.onReactionLongPress,
    this.onSwipeReply,
    this.onMenu,
    this.onLongSelect,
    this.onSecondaryMenu,
    this.onTap,
    this.leadingAvatar,
    this.onAvatarTap,
    this.onAvatarLongPress,
    this.reserveAvatarGutter = false,
  });

  /// Conversations `ChatMessage.status` for outgoing ticks.
  final int sendStatus;

  final String text;

  /// External / peer / Direct translation shown under the bubble.
  final BubbleTranslation? translation;

  /// True while a Translate request for this message is in flight.
  final bool translating;

  /// When set and carrying a media URL, render download / image UI.
  final ChatMessage? message;

  /// Owning conversation key ([ChatRef.key]) for media download / DB writes.
  final String? chatKey;

  /// This inbound group message addressed us (nick / MUC PM).
  ///
  /// Draws a soft accent tint on the bubble (Telegram flashes selection on
  /// unread mentions; we keep a light persistent tint so the row stays
  /// recognizable after the flash would have ended) and bolds matched nicks.
  final bool mentionsMe;

  /// Our nick / localpart used to bold highlight spans in [text].
  final List<String> highlightNicks;

  final DateTime time;
  final BubbleSide side;

  /// Track (+ optional Gajim trust) this message actually used.
  ///
  /// Defaults to [const MessageSecurity.plaintext()]: a bubble that forgets to say so would
  /// claim "no encryption" for an encrypted message — the one mistake this
  /// label must never make.
  final MessageSecurity encMode;

  /// Reaction chips to draw under the bubble (XEP-0444).
  final List<ReactionGroup> reactions;

  /// Tapping a reaction chip toggles it.
  final void Function(String emoji)? onReact;

  /// Long-press a reaction chip to see who reacted.
  final void Function(ReactionGroup reaction)? onReactionLongPress;

  /// Touch long-press enters message multi-select on mobile instead of
  /// opening the action menu.
  final VoidCallback? onLongSelect;

  /// Swipe right on the row to reply (Telegram swipe-to-reply).
  final VoidCallback? onSwipeReply;

  /// True once the sender retracted this message (XEP-0424).
  final bool retracted;

  /// True once this message was corrected (XEP-0308).
  final bool edited;

  /// Whether we sent it.
  final bool mine;

  /// Share of the conversation that has read this outgoing message.
  ///
  /// Null hides the ring. A 1:1 chat is only 0 or 1. A private non-anonymous
  /// room can sit in between. The ticks beside the time are send and delivery,
  /// not this.
  final double? readFraction;

  /// Opens who has and has not read. Null leaves the ring untappable.
  final VoidCallback? onReadRing;

  /// This message is part of the current selection.
  final bool selected;

  /// Corner shape, from this conversation's appearance setting.
  final BubbleStyle bubbleStyle;

  /// The chat is in selection mode.
  ///
  /// A tap means "select" rather than "open", which is the whole reason the
  /// mode exists — and the reason a selected bubble still has to be drawn, since
  /// the user needs to see what they picked.
  final bool selectionMode;

  /// Optional monocles thread identicon badge (shown when feature is on).
  final Widget? threadIdenticon;

  /// Origin-id of the message this one replies to, or empty.
  final String replyTo;

  /// The quoted text, copied onto this row rather than looked up.
  ///
  /// Copied because the quoted message is the one most likely to disappear: a
  /// retraction is one tap away, and a quote that empties out the moment its
  /// target is deleted leaves the reader with "replying to" and nothing under
  /// it.
  final String replyBody;

  /// Nickname of the quoted message's author.
  final String replyAuthor;

  /// Tap the monocles-style reply card → jump to the original (when found).
  final VoidCallback? onReplyTap;

  /// Origin chat bare JID for a XEP-0297 forward (empty when none).
  final String forwardFromJid;

  /// Original author label on a forward card.
  final String forwardAuthor;

  /// Inner plaintext of a forwarded message.
  final String forwardBody;

  /// Tap the forward card → open/join the origin conversation.
  final VoidCallback? onForwardTap;

  /// Brief flash after jumping here from a reply card (monocles scale flash).
  final bool highlighted;

  /// Shown above the bubble in group chats, tinted per sender.
  final String? senderName;
  final Color? senderColor;

  /// Mobile taps and desktop long presses use the bubble's global bounds.
  /// A tap inside the bubble also supplies its exact global position.
  final void Function(Rect anchor, {Offset? pointer})? onMenu;

  /// Desktop secondary-click (right-click) menu. Separate from [onMenu] so
  /// multi-select can show the selection menu on right-click while touch
  /// long-press keeps its own behaviour.
  final void Function(Rect anchor, Offset globalPosition)? onSecondaryMenu;

  final VoidCallback? onTap;

  /// Sender avatar on the outside edge of the first bubble in a run.
  final Widget? leadingAvatar;

  /// Conversations `onContactPictureClicked` → insert a conference mention.
  final VoidCallback? onAvatarTap;

  /// Opens the occupant menu, or addresses a reply for a private message.
  final ValueChanged<BuildContext>? onAvatarLongPress;

  /// Keep the avatar column width even when [leadingAvatar] is null (merged
  /// consecutive messages still line up with the first bubble in the group).
  final bool reserveAvatarGutter;

  QuoteContent? _quote({
    required bool selectable,
    required BubbleColors colors,
  }) {
    if (retracted) return null;
    if (forwardBody.isNotEmpty) {
      return QuoteContent(
        colors: colors.quote,
        kind: QuoteKind.forward,
        body: forwardBody,
        author: forwardAuthor,
        onTap: onForwardTap,
      );
    }
    final linked = replyTo.isNotEmpty;
    if (!linked && replyBody.isEmpty) return null;
    return QuoteContent(
      colors: colors.quote,
      kind: linked ? QuoteKind.reply : QuoteKind.unlinked,
      body: replyBody,
      author: replyAuthor,
      onTap: onReplyTap,
      selectable: selectable,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tg = context.appColors;
    final desktop = AppLayout.isDesktop;
    final mine = this.mine || side == BubbleSide.outgoing;
    final caption = translation;
    final hasTranslation = caption != null && !caption.isEmpty;
    final item = retracted ? null : message;
    final isSticker =
        item != null && StickerMessageMeta.parse(item.mediaName) != null;
    final file = !isSticker && item != null && item.hasAttachment;
    final mime = item?.attachmentMime ?? '';
    final visualMedia = mime.startsWith('image/') || mime.startsWith('video/');
    final body = isSticker
        ? ''
        : file
        ? _attachmentCaption(item, text)
        : text;
    final selectable =
        desktop && !selectionMode && !retracted && !encMode.decryptionFailed;
    final colors = BubbleColors.message(
      scheme,
      mine: mine,
      mentionsMe: mentionsMe,
    );
    final quote = _quote(selectable: selectable, colors: colors);
    final transcript =
        quote != null || file || retracted || encMode.decryptionFailed
        ? null
        : parseMergedTranscript(body);
    final failed = mine && sendStatus == MessageSendStatus.sendFailed;
    // Only pictures and video covers can stand on their own over wallpaper.
    final standalone = file && body.isEmpty && quote == null;
    final unframed = isSticker || (standalone && visualMedia);
    final inlineMetadata = standalone && !visualMedia;
    final metadata = unframed ? colors.unframed : colors;
    final bodyStyle = (theme.textTheme.bodyLarge ?? const TextStyle()).copyWith(
      color: colors.bubbleBody,
      height: 1.32,
    );
    final previewChat =
        item == null ||
            transcript != null ||
            item.security.decryptionFailed ||
            item.queueToken != null ||
            item.sendStatus == MessageSendStatus.sendFailed ||
            item.sendStatus == MessageSendStatus.waiting ||
            !body.contains(_webLink)
        ? null
        : ChatRef.tryParse(chatKey);
    final geo = retracted ? null : GeoPoint.tryParse(body);

    // Telegram ChatMessageCell checkbox: left of the bubble for both sides.
    // Keep the checkbox bottom-aligned, independently of the avatar. Do not wrap the
    // row in IntrinsicHeight to "center" this — bodyColumn is a LayoutBuilder,
    // and IntrinsicHeight + LayoutBuilder yields zero-size rows (hit-test /
    // semantics / Tooltip ticker failures on every visible bubble).
    final checkbox = selectionMode
        ? Padding(
            padding: const EdgeInsets.only(right: 8, bottom: 2),
            child: Icon(
              selected ? Icons.check_circle : Icons.circle_outlined,
              size: 22,
              color: selected ? tg.accent : tg.textSecondary,
            ),
          )
        : null;

    // Captured from the bubble itself, not the row: centring the menu on the
    // full-width row puts it in the middle of the chat pane on desktop, far
    // from the message the user clicked.
    BuildContext? bubbleContext;
    final bubblePadding = unframed
        ? EdgeInsets.zero
        : const EdgeInsets.symmetric(
            horizontal: AppDimens.bubblePaddingH + 4,
            vertical: AppDimens.bubblePaddingV,
          );

    Widget metadataSurface(Widget child) {
      if (!unframed) {
        return Padding(padding: const EdgeInsets.only(top: 1), child: child);
      }
      // The media stays flush with the gutter. Only its captionless metadata
      // needs a predictable background over wallpaper and selection overlays.
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: metadata.background,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: child,
          ),
        ),
      );
    }

    Widget bubble(double availableWidth) => Builder(
      builder: (context) {
        bubbleContext = context;
        return CustomPaint(
          painter: unframed
              ? null
              : _BubblePainter(
                  color: colors.background,
                  side: side,
                  tail: AppDimens.bubbleTailSize,
                  style: bubbleStyle,
                ),
          child: Padding(
            padding: bubblePadding,
            child: IntrinsicWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (threadIdenticon != null)
                    Align(
                      alignment: mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: threadIdenticon!,
                      ),
                    ),
                  if (quote != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      // A preview may widen a short reply, but should not force
                      // a desktop bubble to span the pane. Full quotes wrap normally.
                      child: ConstrainedBox(
                        constraints: quote.preview
                            ? const BoxConstraints(minWidth: 132, maxWidth: 292)
                            : const BoxConstraints(),
                        child: Material(
                          color: quote.colors.background,
                          borderRadius: BorderRadius.circular(
                            AppDimens.menuRadius,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: quote,
                        ),
                      ),
                    ),
                  if (isSticker || file)
                    Align(
                      alignment: mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: isSticker
                          ? StickerMessageView(message: item, chatKey: chatKey)
                          : MediaAttachment(
                              availableWidth: availableWidth,
                              message: item,
                              chatKey: chatKey,
                              metadata: inlineMetadata
                                  ? _MetaRow(
                                      colors: metadata,
                                      time: time,
                                      sendStatus: sendStatus,
                                      mine: mine,
                                      encMode: encMode,
                                    )
                                  : null,
                              colors: colors,
                            ),
                    ),
                  if (file && body.isNotEmpty) const SizedBox(height: 4),
                  if (transcript != null)
                    _MergedForward(
                      groups: transcript,
                      bubbleColors: colors,
                      enabled: !selectionMode && !failed,
                    )
                  else if (geo != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: LocationPreview(
                        key: ValueKey((chatKey, message?.id, message?.sender)),
                        point: geo,
                        allowTiles: () async =>
                            await automaticPreviewTimeline(
                              chatKey,
                              message,
                              resource: PreviewResource.map,
                            ) !=
                            null,
                      ),
                    )
                  else if (body.isNotEmpty)
                    LinkifiedText(
                      selectable: selectable,
                      text: body,
                      style: bodyStyle,
                      highlightNicks: highlightNicks,
                      mentionStyle: bodyStyle.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.bubbleLink,
                      ),
                      linkStyle: colors.linkStyle(bodyStyle),
                      quoteColor: colors.bubbleMeta,
                    ),
                  if (previewChat != null && item != null)
                    if (previewForBody(body, limit: 1) case final preview?)
                      MessageLinkPreview(
                        chat: previewChat,
                        message: item,
                        url: preview.url,
                      ),
                  if (!inlineMetadata)
                    metadataSurface(
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerEnd,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (edited && !retracted)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: GestureDetector(
                                  onTap: message == null || chatKey == null
                                      ? null
                                      : () => showMessageDetails(
                                          context,
                                          chatKey!,
                                          message!,
                                        ),
                                  child: Text(
                                    context.l10n.edited,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: metadata.bubbleMeta,
                                    ),
                                  ),
                                ),
                              ),
                            _MetaRow(
                              colors: metadata,
                              time: time,
                              sendStatus: sendStatus,
                              mine: mine,
                              encMode: encMode,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );

    // Conversations bubble_avatar_size is 48dp; keep a bit smaller so the
    // Telegram-style bubble still dominates the row.
    const avatarRadius = 18.0;
    const avatarGutterWidth = avatarRadius * 2 + 6;

    // Cap width only (no Flexible around the bubble). Leave room for the
    // read ring so the row cannot overflow by ring + full-width bubble.
    final bodyColumn = LayoutBuilder(
      builder: (context, constraints) {
        const ringSlot = 15.0 + 4.0;
        final hasRing = mine && readFraction != null;
        final bounds = constraints.loosen().deflate(
          EdgeInsets.only(left: hasRing ? ringSlot : 0),
        );
        final bubbleCap = ConstrainedBox(
          constraints: bounds,
          child: bubble(bounds.deflate(bubblePadding).maxWidth),
        );
        return Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            if (senderName != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 2, left: 4, right: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (mentionsMe) ...[
                      Icon(Icons.alternate_email, size: 14, color: tg.accent),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        senderName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: senderColor ?? scheme.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (hasRing) ...[
                  ReadRing(fraction: readFraction!, onTap: onReadRing),
                  const SizedBox(width: 4),
                ],
                bubbleCap,
              ],
            ),
            MotionCollapse(
              visible: !retracted && (translating || hasTranslation),
              child: Padding(
                padding: EdgeInsets.only(
                  top: 4,
                  left: mine ? 0 : 12,
                  right: mine ? 12 : 0,
                ),
                child: translating
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tg.textSecondary,
                        ),
                      )
                    : caption == null || caption.isEmpty
                    ? const SizedBox.shrink()
                    : _TranslationCaption(translation: caption),
              ),
            ),
            MotionCollapse(
              visible: reactions.isNotEmpty && !retracted,
              child: Padding(
                padding: EdgeInsets.only(
                  top: 3,
                  left: mine ? 0 : 10,
                  right: mine ? 10 : 0,
                ),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  alignment: mine ? WrapAlignment.end : WrapAlignment.start,
                  children: [
                    for (final reaction in reactions)
                      ReactionChip(
                        key: ValueKey(reaction.emoji),
                        reaction: reaction,
                        onTap: onReact == null
                            ? null
                            : () => onReact!(reaction.emoji),
                        onLongPress: onReactionLongPress == null
                            ? null
                            : () => onReactionLongPress!(reaction),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );

    // Selection checkbox sits leftmost (before the avatar), matching Telegram
    // action-mode rows and keeping the avatar glued to the bubble column.
    final avatarGutter = (reserveAvatarGutter || leadingAvatar != null)
        ? SizedBox(
            width: avatarGutterWidth,
            child: leadingAvatar == null
                ? null
                : Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: mine ? 6 : 0,
                      end: mine ? 0 : 6,
                    ),
                    child: Builder(
                      builder: (anchor) {
                        final longPress = onAvatarLongPress == null
                            ? null
                            : () => onAvatarLongPress!(anchor);
                        return GestureDetector(
                          onTap: onAvatarTap,
                          onLongPress: longPress,
                          onSecondaryTap: message?.privateRecipient == null
                              ? longPress
                              : null,
                          behavior: HitTestBehavior.opaque,
                          child: onAvatarTap == null && longPress == null
                              ? leadingAvatar
                              : Semantics(
                                  button: true,
                                  label: senderName,
                                  excludeSemantics: true,
                                  child: leadingAvatar,
                                ),
                        );
                      },
                    ),
                  ),
          )
        : null;
    // Anchor the avatar to the sender name as the message grows below it.
    final content = avatarGutter == null
        ? bodyColumn
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!mine) avatarGutter,
              Expanded(child: bodyColumn),
              if (mine) avatarGutter,
            ],
          );
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        ?checkbox,
        Expanded(child: content),
      ],
    );

    final selectionTint = Theme.of(context).colorScheme.primaryContainer
        .withValues(alpha: 0.5);
    final tint = highlighted
        ? tg.accent.withValues(alpha: 0.14)
        : selected
        ? selectionTint
        : selectionTint.withValues(alpha: 0);
    return AnimatedContainer(
      // Selection / reply-jump tint is on the row, not the bubble paint.
      // Fading through a transparent version of the tint (rather than
      // `Colors.transparent`) keeps the hue from flashing grey on dark themes.
      duration: motionDuration(context, kMotionFast),
      curve: kMotionFastCurve,
      color: tint,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Builder(
        builder: (rowContext) {
          Rect? bubbleRect() {
            final box =
                (bubbleContext ?? rowContext).findRenderObject() as RenderBox?;
            if (box == null || !box.hasSize) return null;
            return box.localToGlobal(Offset.zero) & box.size;
          }

          void openMenu({Offset? pointer, bool secondary = false}) {
            final anchor = bubbleRect();
            if (anchor == null) return;
            if (secondary && pointer != null && onSecondaryMenu != null) {
              onSecondaryMenu!(anchor, pointer);
            } else {
              onMenu?.call(anchor, pointer: pointer);
            }
          }

          final tapOpensMenu =
              !selectionMode &&
              onMenu != null &&
              (failed || (!desktop && !retracted && onTap == null));
          return GestureDetector(
            onTap: tapOpensMenu ? null : onTap,
            onTapUp: tapOpensMenu
                ? (event) =>
                      openMenu(pointer: desktop ? null : event.globalPosition)
                : null,
            onLongPressStart: desktop && onMenu != null
                ? (event) => openMenu(pointer: event.globalPosition)
                : null,
            onLongPress: desktop ? null : onLongSelect,
            onSecondaryTapUp: onSecondaryMenu == null && onMenu == null
                ? null
                : (event) =>
                      openMenu(pointer: event.globalPosition, secondary: true),
            behavior: HitTestBehavior.opaque,
            child: _SwipeToReply(
              enabled:
                  !desktop &&
                  onSwipeReply != null &&
                  !selectionMode &&
                  !retracted,
              onReply: onSwipeReply,
              child: row,
            ),
          );
        },
      ),
    );
  }
}

/// A merged forward stays one bubble. The preview is deliberately plain text:
/// links in the quoted conversation only become interactive in the full view.
class _MergedForward extends StatelessWidget {
  const _MergedForward({
    required this.groups,
    this.bubbleColors,
    this.enabled = true,
  });

  final List<QuotedTranscriptGroup> groups;
  final BubbleColors? bubbleColors;
  final bool enabled;

  void _open(BuildContext context) {
    if (AppLayout.isDesktop) {
      final windows = DesktopWindows.maybeOf(context);
      if (windows != null) {
        windows.showTask(
          DesktopTask.forwardedTranscript,
          (context) => Scaffold(body: _fullTranscript(context)),
          reuseExisting: false,
        );
        return;
      }
      showAdaptivePanel<void>(
        context: context,
        title: context.l10n.forwardedTranscript,
        size: FormSize.large,
        scrollable: false,
        builder: _fullTranscript,
      );
      return;
    }
    Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (context) => ExpressiveScaffold(
          title: context.l10n.forwardedTranscript,
          body: SafeArea(top: false, child: _fullTranscript(context)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final type = theme.textTheme;
    final inset = bubbleColors == null;
    final colors =
        bubbleColors ??
        BubbleColors.message(theme.colorScheme, mine: false, mentionsMe: false);
    final title = context.l10n.forwardedTranscript;
    final accent = colors.bubbleLink;
    final header = Row(
      children: [
        Icon(Icons.forum_outlined, size: 18, color: accent),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: type.titleSmall?.copyWith(color: accent),
          ),
        ),
        if (enabled) Icon(Icons.chevron_right, size: 20, color: accent),
      ],
    );
    final preview = Table(
      columnWidths: const {
        0: MinColumnWidth(IntrinsicColumnWidth(), FractionColumnWidth(.4)),
      },
      children: [
        for (final group in groups.take(3))
          TableRow(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8, bottom: 2),
                child: ColoredEmojiText(
                  group.sender,
                  style: type.labelLarge?.copyWith(color: colors.bubbleBody),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ColoredEmojiText(
                group.nested == null
                    ? _excerpt(group.body)
                    : context.l10n.previewTranscript,
                style: type.bodyMedium?.copyWith(color: colors.bubbleMeta),
                maxLines: groups.length == 1 ? 3 : 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
      ],
    );
    final radius = BorderRadius.circular(AppDimens.controlRadius);
    return Material(
      color: inset ? colors.background : Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: enabled ? () => _open(context) : null,
        child: Semantics(
          button: enabled,
          child: Container(
            width: 292,
            padding: inset
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 3),
                header,
                const SizedBox(height: 6),
                preview,
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _excerpt(String body) {
    // Bound emoji shaping even when the whole conversation shares one header.
    final excerpt = body.trim().characters.take(120).toString();
    return groups.length == 1 ? excerpt : excerpt.replaceAll('\n', ' ');
  }

  Widget _fullTranscript(BuildContext context) {
    final theme = Theme.of(context);
    return SelectionArea(
      child: ListView.separated(
        shrinkWrap: AppLayout.isDesktop,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: groups.length,
        separatorBuilder: (_, _) => const SizedBox(height: 16),
        itemBuilder: (context, index) {
          final group = groups[index];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  ColoredEmojiText(
                    group.sender,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  Text(
                    group.timestamp,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (group.nested case final nested?)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _MergedForward(groups: nested),
                )
              else
                LinkifiedText(
                  text: group.body,
                  style: theme.textTheme.bodyLarge!.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// One emoji's chip: the glyph, how many people, and whether we are among
/// them.
///
/// The count is on the chip rather than hidden behind a long press because the
/// question a reader asks first is "is this what I thought", not "who".
class ReactionChip extends StatelessWidget {
  const ReactionChip({
    super.key,
    required this.reaction,
    this.onTap,
    this.onLongPress,
  });

  final ReactionGroup reaction;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final duration = reduceMotion ? Duration.zero : kMotionFast;
    final mine = reaction.mine;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: duration,
          curve: kMotionFastCurve,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: mine ? scheme.primaryContainer : scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(reaction.emoji, style: emojiTextStyle(fontSize: 14)),
              if (reaction.count > 1) ...[
                const SizedBox(width: 4),
                Text(
                  '${reaction.count}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: mine
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Receipt ticks for one message, or null when there is nothing to draw.
///
/// Clock while the stanza is still local or mid-flight, one tick once it is
/// on the socket ([MessageSendStatus.send]), two on a delivery receipt.
/// Read is the ring, not a tick. Incoming messages carry no ticks at all.
///
/// A plain function so the mapping can be checked without building the bubble.
IconData? receiptTicks({
  required bool mine,
  required bool failed,
  required bool pending,
  required bool delivered,
  required bool sent,
}) {
  if (!mine) return null;
  if (failed) return Icons.error_outline;
  if (pending) return Icons.schedule;
  if (delivered) return Icons.done_all;
  if (sent) return Icons.done;
  return null;
}

const double _receiptSize = 14;

/// Timestamp, receipt ticks and the track (+ trust) this message used.
class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.colors,
    required this.time,
    required this.sendStatus,
    required this.mine,
    required this.encMode,
  });

  final BubbleColors colors;
  final DateTime time;
  final int sendStatus;
  final bool mine;
  final MessageSecurity encMode;

  String get _timeText {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = sendStatus;
    final isFailed = status == MessageSendStatus.sendFailed;
    final isDelivered = MessageSendStatus.isDelivered(status);
    final pending = MessageSendStatus.isPending(status);
    final ticks = receiptTicks(
      mine: mine,
      failed: isFailed,
      pending: pending,
      delivered: isDelivered,
      sent: status == MessageSendStatus.send,
    );
    final tickColor = isFailed ? colors.bubbleError : colors.bubbleMeta;
    final warn = encMode.emphasizeWarning;
    final labelColor = warn ? colors.bubbleError : colors.bubbleMeta;
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _timeText,
          style: theme.textTheme.labelSmall?.copyWith(
            height: 1.1,
            color: tickColor,
          ),
        ),
        if (ticks != null) ...[
          const SizedBox(width: 3),
          Semantics(
            label: messageDeliveryLabel(l10n, status),
            child: pending
                ? _SendingClock(color: tickColor)
                : Icon(ticks, size: _receiptSize, color: tickColor),
          ),
        ],
        const SizedBox(width: 5),
        Tooltip(
          message: encMode.tooltip(l10n),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(encMode.icon, size: 13, color: labelColor),
              const SizedBox(width: 2),
              Text(
                encMode.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  height: 1.1,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.3,
                  color: labelColor,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A single dial keeps the rim and hands concentric at small sizes.
class _SendingClock extends StatefulWidget {
  const _SendingClock({required this.color});

  final Color color;

  @override
  State<_SendingClock> createState() => _SendingClockState();
}

class _SendingClockState extends State<_SendingClock>
    with SingleTickerProviderStateMixin {
  // A full 12-hour cycle loops seamlessly, with 3.6 seconds per minute turn.
  static const _rotationDuration = Duration(milliseconds: 43200);
  late final _rotation = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final period = motionDuration(context, _rotationDuration);
    if (period == Duration.zero) {
      _rotation.reset();
    } else if (!_rotation.isAnimating) {
      _rotation.repeat(period: period);
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.square(_receiptSize),
      painter: _SendingClockPainter(color: widget.color, rotation: _rotation),
    ),
  );
}

class _SendingClockPainter extends CustomPainter {
  _SendingClockPainter({required this.color, required this.rotation})
    : super(repaint: rotation);

  final Color color;
  final Animation<double> rotation;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final radius = (size.shortestSide - stroke.strokeWidth) / 2 - 1;
    canvas.drawCircle(center, radius, stroke);

    // Start at 10:10 so even a brief send or reduced motion shows both hands.
    final hours = 10 + 10 / 60 + rotation.value * 12;
    Offset tip(double turns, double length) =>
        center + Offset.fromDirection((turns - 0.25) * 2 * math.pi, length);
    final hour = tip(hours / 12, radius * 0.46);
    final minute = tip(hours, radius * 0.6);
    final hands = Path()
      ..moveTo(hour.dx, hour.dy)
      ..lineTo(center.dx, center.dy)
      ..lineTo(minute.dx, minute.dy);
    canvas.drawPath(hands, stroke);
  }

  @override
  bool shouldRepaint(_SendingClockPainter old) =>
      old.color != color || old.rotation != rotation;
}

/// Centred pill used to separate days in the message list.
class DateSeparator extends StatelessWidget {
  const DateSeparator({super.key, required this.date});

  final DateTime date;

  String _label(AppLocalizations l10n) {
    final now = DateTime.now();
    if (DateUtils.isSameDay(date, now)) return l10n.today;
    if (DateUtils.isSameDay(date, DateUtils.addDaysToDate(now, -1))) {
      return l10n.yesterday;
    }
    return l10n.chatDate(date);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: scheme.primary,
            shape: const StadiumBorder(),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Text(
              _label(l10n),
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One centred line for a retracted message. The row stays in the database;
/// the eye opens what was sent.
class RetractedNotice extends StatelessWidget {
  const RetractedNotice({
    super.key,
    required this.message,
    required this.chatKey,
    required this.label,
  });

  final ChatMessage message;
  final String chatKey;
  final String label;

  @override
  Widget build(BuildContext context) =>
      TranscriptNotice(label, onView: () => _showOriginal(context));

  void _showOriginal(BuildContext context) {
    final l10n = context.l10n;
    final file = message.hasAttachment;
    final body = file
        ? _attachmentCaption(message, message.body)
        : message.body;
    final failed = message.security.decryptionFailed;
    showAdaptiveForm<void>(
      context: context,
      builder: (ctx) => AdaptiveDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!failed && file)
              MediaAttachment(message: message, chatKey: chatKey),
            if (failed)
              Text(l10n.unableToDecrypt)
            else if (body.trim().isNotEmpty)
              SelectableText.rich(
                colorEmojiSpan(body, style: Theme.of(ctx).textTheme.bodyLarge),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
  }
}

/// Marker (caption, upright) then body (italic). Marker stays visually distinct.
class _TranslationCaption extends StatelessWidget {
  const _TranslationCaption({required this.translation});

  final BubbleTranslation translation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final marker = translation.marker;
    final body = translation.text.trimRight();
    final bodyStyle = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontStyle: FontStyle.italic,
      height: 1.3,
    );
    final markStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      height: 1.3,
    );
    if (marker.isEmpty) {
      return ColoredEmojiText(body, style: bodyStyle);
    }
    if (body.isEmpty) {
      return ColoredEmojiText(marker, style: markStyle);
    }
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: marker, style: markStyle),
          ...colorEmojiSpans(' $body', style: bodyStyle),
        ],
      ),
    );
  }
}

/// Horizontal drag-right reply affordance. Keeps the row in place with a small
/// snap-back animation; the callback fires once the drag crosses the threshold.
class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({
    required this.enabled,
    required this.onReply,
    required this.child,
  });

  final bool enabled;
  final VoidCallback? onReply;
  final Widget child;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  static const double _maxDrag = 84;
  static const double _trigger = 56;
  double _drag = 0;
  bool _animating = false;

  void _onStart(DragStartDetails _) {
    if (!widget.enabled) return;
    setState(() => _animating = false);
  }

  void _onUpdate(DragUpdateDetails d) {
    if (!widget.enabled) return;
    final next = (_drag + d.delta.dx).clamp(0.0, _maxDrag);
    if (next != _drag) setState(() => _drag = next);
  }

  void _onEnd(DragEndDetails _) {
    if (!widget.enabled) return;
    final fire = _drag >= _trigger;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    setState(() {
      _animating = !reduce;
      _drag = 0;
    });
    if (fire) {
      HapticFeedback.lightImpact();
      widget.onReply?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final scheme = Theme.of(context).colorScheme;
    final progress = (_drag / _trigger).clamp(0.0, 1.0);
    return GestureDetector(
      onHorizontalDragStart: _onStart,
      onHorizontalDragUpdate: _onUpdate,
      onHorizontalDragEnd: _onEnd,
      onHorizontalDragCancel: () => setState(() => _drag = 0),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerLeft,
        children: [
          if (_drag > 0)
            Positioned(
              left: 8,
              child: Opacity(
                opacity: progress,
                child: Transform.scale(
                  scale: 0.7 + 0.3 * progress,
                  child: Icon(
                    Icons.reply_rounded,
                    color: scheme.primary,
                    size: 22,
                  ),
                ),
              ),
            ),
          AnimatedContainer(
            duration: _animating ? kMotionFast : Duration.zero,
            curve: kMotionFastCurve,
            transform: Matrix4.translationValues(_drag, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
