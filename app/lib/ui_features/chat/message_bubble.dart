// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chat bubble translated from Telegram for Android's `ChatMessageCell`
// (GPL-2.0-or-later): rounded body with a corner tail, timestamp sitting
// on the same baseline as the text, and read receipts. Colours come from
// the theme.

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/chat/appearance.dart';
import 'package:resonchat/ui_features/chat/linkified_text.dart';
import 'package:resonchat/ui_features/chat/location_preview.dart';
import 'package:resonchat/ui_features/chat/media_attachment.dart';
import 'package:resonchat/ui_features/chat/message_details.dart';
import 'package:resonchat/ui_features/chat/message_security.dart';
import 'package:resonchat/ui_features/chat/read_ring.dart';
import 'package:resonchat/ui_features/chat/sticker_message_view.dart';
import 'package:resonchat/ui_features/chat/transcript_notice.dart';

enum BubbleSide { incoming, outgoing }

/// Hide the raw share URL, or the filename shown while an upload is in
/// flight, when the media chrome already represents the file.
bool _shouldHideUrlBody(ChatMessage? message, String text) {
  if (message == null) return false;
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  if (message.mediaUrl.isNotEmpty &&
      (trimmed == message.mediaUrl.trim() ||
          trimmed.split('\n').first.trim() == message.mediaUrl.trim())) {
    return true;
  }
  return message.localPath.isNotEmpty &&
      message.mediaName.isNotEmpty &&
      trimmed == message.mediaName.trim();
}

bool _showsAttachment(ChatMessage? message) {
  if (message == null) return false;
  return message.mediaUrl.isNotEmpty || message.localPath.isNotEmpty;
}

/// Paints a rounded rectangle whose one corner is squared off, forming the
/// tail that points at the sender.
class _BubblePainter extends CustomPainter {
  _BubblePainter({
    required this.color,
    required this.side,
    required this.radius,
    required this.tail,
    required this.style,
  });

  final Color color;
  final BubbleSide side;
  final double radius;
  final double tail;
  final BubbleStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final mine = side == BubbleSide.outgoing;
    // A square bubble has no tail: the point of that style is a flat, system-like
    // row, and leaving a tail on it looks like a bug rather than a choice.
    final tailSize = style == BubbleStyle.square ? 0.0 : tail;
    final radii = bubbleRadii(style, mine);

    final path = Path();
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
      old.radius != radius ||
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
    this.quickReaction = '',
    this.onReactionLongPress,
    this.onSwipeReply,
    this.onMenu,
    this.onSecondaryMenu,
    this.textSelecting = false,
    this.onTextSelectionChanged,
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

  /// Tapping a chip toggles it; offered the whole quick set for a new one.
  final void Function(String emoji)? onReact;

  /// Emoji sent by double-tapping this bubble (Telegram quick reaction).
  final String quickReaction;

  /// Long-press a reaction chip to see who reacted.
  final void Function(ReactionGroup reaction)? onReactionLongPress;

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

  /// Opens the message menu for this bubble. [Rect] is the bubble in global
  /// coordinates, so the card opens beside the message rather than in the
  /// middle of the full-width row.
  ///
  /// Wired to long-press on touch and to secondary (right) click on desktop:
  /// a mouse has no long-press, and right-click is the gesture users already
  /// reach for on a computer. Both paths are live on a touchscreen desktop.
  final void Function(Rect anchor)? onMenu;

  /// Desktop secondary-click (right-click) menu. Separate from [onMenu] so
  /// multi-select can show the selection menu on right-click while touch
  /// long-press keeps its own behaviour.
  final void Function(Rect anchor)? onSecondaryMenu;

  /// While the anchored menu is open on a text message, the body is a
  /// selection the user can shrink. [onTextSelectionChanged] reports the
  /// current slice, including the initial full body.
  final bool textSelecting;
  final ValueChanged<String>? onTextSelectionChanged;

  final VoidCallback? onTap;

  /// Occupant avatar to the left of an incoming group bubble (Conversations
  /// contact picture). Null when the row has no avatar (or chrome is merged).
  final Widget? leadingAvatar;

  /// Conversations `onContactPictureClicked` → insert a conference mention.
  final VoidCallback? onAvatarTap;

  /// Occupant menu (same sheet as room profile). Must not fall through to the
  /// message long-press handler.
  final ValueChanged<BuildContext>? onAvatarLongPress;

  /// Keep the avatar column width even when [leadingAvatar] is null (merged
  /// consecutive messages still line up with the first bubble in the group).
  final bool reserveAvatarGutter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tg = context.appColors;
    final mine = this.mine || side == BubbleSide.outgoing;
    final caption = translation;
    final hasTranslation = caption != null && !caption.isEmpty;
    final stickerMeta = !retracted && message != null
        ? StickerMessageMeta.parse(message!.mediaName)
        : null;
    final isSticker = stickerMeta != null;
    final baseColor = mine
        ? scheme.primaryContainer
        : scheme.surfaceContainerHigh;
    final color = isSticker
        ? Colors.transparent
        : (mentionsMe && !mine
              ? Color.alphaBlend(
                  scheme.primary.withValues(alpha: 0.14),
                  baseColor,
                )
              : baseColor);
    final bodyStyle = (theme.textTheme.bodyLarge ?? const TextStyle()).copyWith(
      color: mine ? scheme.onTertiaryContainer : scheme.onSecondaryContainer,
      height: 1.32,
    );
    final geo = retracted ? null : GeoPoint.tryParse(text);

    // Telegram ChatMessageCell checkbox: left of the bubble for both sides.
    // Keep the checkbox bottom-aligned, independently of the avatar. Do not wrap the
    // row in IntrinsicHeight to "center" this — bodyColumn is a LayoutBuilder,
    // and IntrinsicHeight + LayoutBuilder yields zero-size rows (hit-test /
    // semantics / Tooltip ticker failures on every visible bubble).
    final checkbox = selectionMode
        ? Padding(
            padding: const EdgeInsets.only(right: 8, bottom: 2),
            child: PageTransitionSwitcher(
              duration: motionDuration(context, kMotionFast),
              layoutBuilder: pageTransitionLayout(alignment: Alignment.center),
              transitionBuilder: (child, primary, secondary) =>
                  FadeThroughTransition(
                    animation: primary,
                    secondaryAnimation: secondary,
                    fillColor: Colors.transparent,
                    child: child,
                  ),
              child: Icon(
                selected ? Icons.check_circle : Icons.circle_outlined,
                key: ValueKey(selected),
                size: 22,
                color: selected ? tg.accent : tg.textSecondary,
              ),
            ),
          )
        : null;

    // Captured from the bubble itself, not the row: centring the menu on the
    // full-width row puts it in the middle of the chat pane on desktop, far
    // from the message the user clicked.
    BuildContext? bubbleContext;
    final bubble = Builder(
      builder: (context) {
        bubbleContext = context;
        return CustomPaint(
          painter: _BubblePainter(
            color: color,
            side: side,
            radius: AppDimens.bubbleRadius,
            tail: AppDimens.bubbleTailSize,
            style: bubbleStyle,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppDimens.bubblePaddingH + 4,
              AppDimens.bubblePaddingV,
              AppDimens.bubblePaddingH + 4,
              AppDimens.bubblePaddingV,
            ),
            // Width comes only from body / media / meta. The reply card reports
            // zero intrinsic width and then stretches to that sibling width, so a
            // long quote never widens the bubble (monocles in-bubble card).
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
                  if (forwardBody.isNotEmpty && !retracted)
                    _ExcludeFromIntrinsicWidth(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: _QuoteChrome(
                          kind: _QuoteKind.forward,
                          body: forwardBody,
                          author: forwardAuthor,
                          onTap: onForwardTap,
                        ),
                      ),
                    )
                  else if (replyTo.isNotEmpty && !retracted)
                    _ExcludeFromIntrinsicWidth(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: _QuoteChrome(
                          kind: _QuoteKind.reply,
                          body: replyBody,
                          author: replyAuthor,
                          onTap: onReplyTap,
                        ),
                      ),
                    ),
                  if (!retracted && isSticker)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: StickerMessageView(
                        message: message!,
                        chatKey: chatKey,
                      ),
                    )
                  else if (!retracted && _showsAttachment(message))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: MediaAttachment(
                        message: message!,
                        chatKey: chatKey,
                      ),
                    ),
                  if (geo != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: LocationPreview(
                        key: ValueKey((chatKey, message?.id, message?.sender)),
                        point: geo,
                        allowTiles: () async =>
                            await automaticPreviewTimeline(chatKey, message) !=
                            null,
                      ),
                    )
                  else if (!isSticker &&
                      !_shouldHideUrlBody(message, text) &&
                      (textSelecting || text.isNotEmpty))
                    textSelecting
                        ? _SelectingMessageText(
                            text: text,
                            style: bodyStyle,
                            onChanged: onTextSelectionChanged,
                          )
                        // SelectableText is ~3px wider than Text; keep that strip
                        // while idle so long-press does not shift a short bubble.
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Flexible(
                                child: LinkifiedText(
                                  text: text,
                                  style: bodyStyle,
                                  highlightNicks: highlightNicks,
                                  mentionStyle: bodyStyle.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: tg.accent,
                                  ),
                                  linkStyle: bodyStyle.copyWith(
                                    color: tg.accent,
                                    decoration: TextDecoration.underline,
                                    decorationColor: tg.accent,
                                  ),
                                  quoteColor: tg.textSecondary,
                                ),
                              ),
                              const SizedBox(width: 3),
                            ],
                          ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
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
                                  color: mine
                                      ? scheme.onTertiaryContainer.withValues(
                                          alpha: 0.72,
                                        )
                                      : scheme.onSecondaryContainer.withValues(
                                          alpha: 0.76,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        _MetaRow(
                          time: time,
                          sendStatus: sendStatus,
                          mine: mine,
                          encMode: encMode,
                        ),
                      ],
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
        final bubbleCap = ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: constraints.maxWidth - (hasRing ? ringSlot : 0),
          ),
          child: bubble,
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
                    Text(
                      senderName!,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: senderColor ?? scheme.primary,
                        fontWeight: FontWeight.w500,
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
                    padding: const EdgeInsets.only(right: 6),
                    child: Builder(
                      builder: (anchor) => GestureDetector(
                        onTap: onAvatarTap,
                        onLongPress: onAvatarLongPress == null
                            ? null
                            : () => onAvatarLongPress!(anchor),
                        behavior: HitTestBehavior.opaque,
                        child: leadingAvatar,
                      ),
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
              avatarGutter,
              Expanded(child: bodyColumn),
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Builder(
        builder: (rowContext) {
          Rect? bubbleRect() {
            final box =
                (bubbleContext ?? rowContext).findRenderObject() as RenderBox?;
            if (box == null || !box.hasSize) return null;
            return box.localToGlobal(Offset.zero) & box.size;
          }

          void openMenu() {
            final anchor = bubbleRect();
            if (anchor != null) onMenu?.call(anchor);
          }

          void openSecondaryMenu() {
            final anchor = bubbleRect();
            final callback = onSecondaryMenu ?? onMenu;
            if (anchor != null) callback?.call(anchor);
          }

          final failed = mine && sendStatus == MessageSendStatus.sendFailed;
          final canDoubleTapReact =
              !failed &&
              !selectionMode &&
              !textSelecting &&
              !retracted &&
              onReact != null &&
              quickReaction.isNotEmpty &&
              !reactions.any((r) => r.emoji == quickReaction && r.mine);
          return GestureDetector(
            onTap: failed && !selectionMode && !textSelecting && onMenu != null
                ? openMenu
                : onTap,
            onDoubleTap: canDoubleTapReact
                ? () {
                    HapticFeedback.lightImpact();
                    onReact!(quickReaction);
                  }
                : null,
            // While the body is a live selection, this detector must not take
            // the pointer or the handles cannot move.
            onLongPress: textSelecting || onMenu == null ? null : openMenu,
            onSecondaryTapUp:
                textSelecting || (onSecondaryMenu == null && onMenu == null)
                ? null
                : (_) => openSecondaryMenu(),
            behavior: HitTestBehavior.opaque,
            child: _SwipeToReply(
              enabled:
                  onSwipeReply != null &&
                  !selectionMode &&
                  !textSelecting &&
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

/// Body text with a live selection while the message menu is open.
///
/// Starts with the whole body selected. The platform toolbar is suppressed
/// because Copy selection lives on the menu.
class _SelectingMessageText extends StatefulWidget {
  const _SelectingMessageText({
    required this.text,
    required this.style,
    required this.onChanged,
  });

  final String text;
  final TextStyle style;
  final ValueChanged<String>? onChanged;

  @override
  State<_SelectingMessageText> createState() => _SelectingMessageTextState();
}

class _SelectingMessageTextState extends State<_SelectingMessageText> {
  @override
  void initState() {
    super.initState();
    widget.onChanged?.call(widget.text);
    WidgetsBinding.instance.addPostFrameCallback((_) => _selectAll());
  }

  void _selectAll() {
    if (!mounted) return;
    void visit(Element element) {
      if (element is StatefulElement && element.state is EditableTextState) {
        final state = element.state as EditableTextState;
        final value = state.textEditingValue;
        state.userUpdateTextEditingValue(
          value.copyWith(
            selection: TextSelection(
              baseOffset: 0,
              extentOffset: value.text.length,
            ),
          ),
          SelectionChangedCause.longPress,
        );
        state.widget.focusNode.requestFocus();
        return;
      }
      element.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
  }

  @override
  Widget build(BuildContext context) {
    return SelectableText.rich(
      colorEmojiSpan(widget.text, style: widget.style),
      showCursor: false,
      contextMenuBuilder: (context, editableTextState) =>
          const SizedBox.shrink(),
      onSelectionChanged: (selection, _) {
        widget.onChanged?.call(selection.textInside(widget.text));
      },
    );
  }
}

/// Does not contribute to [IntrinsicWidth]; layouts to the width siblings chose.
class _ExcludeFromIntrinsicWidth extends SingleChildRenderObjectWidget {
  const _ExcludeFromIntrinsicWidth({required Widget child})
    : super(child: child);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderExcludeFromIntrinsicWidth();
}

class _RenderExcludeFromIntrinsicWidth extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;
}

/// Reply vs forward: same quote chrome; a short label marks which kind.
enum _QuoteKind { reply, forward }

/// Monocles `in_reply_to_box`: scrim, 5dp bar, label + author + body.
///
/// Same layout for reply and forward; only the label text differs
/// (“回复” / “转发自”).
///
/// Width is forced by the bubble; long quotes wrap inside.
class _QuoteChrome extends StatelessWidget {
  const _QuoteChrome({
    required this.kind,
    required this.body,
    required this.author,
    this.onTap,
  });

  final _QuoteKind kind;
  final String body;
  final String author;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final scrim = scheme.onSurface.withValues(alpha: 0.07);
    final label = kind == _QuoteKind.forward ? l10n.forwardedLabel : l10n.reply;
    final title = author.isEmpty ? label : '$label $author';
    return Material(
      color: scrim,
      elevation: 0,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // monocles: 5dp accent bar.
              ColoredBox(
                color: scheme.primary,
                child: const SizedBox(width: 5),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                      if (body.isNotEmpty)
                        ColoredEmojiText(
                          body,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.3,
                            color: scheme.onSurfaceVariant,
                          ),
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
                PageTransitionSwitcher(
                  duration: duration,
                  layoutBuilder: pageTransitionLayout(
                    alignment: Alignment.center,
                  ),
                  transitionBuilder: (child, primary, secondary) =>
                      FadeThroughTransition(
                        animation: primary,
                        secondaryAnimation: secondary,
                        fillColor: Colors.transparent,
                        child: child,
                      ),
                  child: Text(
                    '${reaction.count}',
                    key: ValueKey(reaction.count),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: mine
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                    ),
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

/// Timestamp, receipt ticks and the track (+ trust) this message used.
class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.time,
    required this.sendStatus,
    required this.mine,
    required this.encMode,
  });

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
    final scheme = theme.colorScheme;
    final status = sendStatus;
    final isFailed = status == MessageSendStatus.sendFailed;
    final isDelivered = MessageSendStatus.isDelivered(status);
    final ticks = receiptTicks(
      mine: mine,
      failed: isFailed,
      pending: MessageSendStatus.isPending(status),
      delivered: isDelivered,
      sent: status == MessageSendStatus.send,
    );
    final tickColor = isFailed ? scheme.error : scheme.onSurfaceVariant;
    final warn = encMode.emphasizeWarning;
    // Shape carries OM/PQ × trust; colour only reinforces warning states.
    final labelColor = warn ? scheme.error : scheme.onSurfaceVariant;
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _timeText,
          style: theme.textTheme.labelSmall?.copyWith(
            color: isFailed ? scheme.error : scheme.onSurfaceVariant,
          ),
        ),
        if (ticks != null) ...[
          const SizedBox(width: 3),
          PageTransitionSwitcher(
            duration: motionDuration(context, kMotionFast),
            layoutBuilder: pageTransitionLayout(alignment: Alignment.center),
            transitionBuilder: (child, primary, secondary) =>
                FadeThroughTransition(
                  animation: primary,
                  secondaryAnimation: secondary,
                  fillColor: Colors.transparent,
                  child: child,
                ),
            child: Icon(
              ticks,
              key: ValueKey(ticks),
              size: 14,
              color: tickColor,
            ),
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

/// Centred pill used to separate days in the message list.
class DateSeparator extends StatelessWidget {
  const DateSeparator({super.key, required this.date});

  final DateTime date;

  String _label(AppLocalizations l10n) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(date.year, date.month, date.day);
    final delta = today.difference(that).inDays;
    if (delta == 0) return l10n.today;
    if (delta == 1) return l10n.yesterday;
    return '${date.day}/${date.month}/${date.year}';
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
    final body = message.body.trim();
    final hideUrl = _shouldHideUrlBody(message, message.body);
    final failed = message.security.decryptionFailed;
    showAdaptiveForm<void>(
      context: context,
      builder: (ctx) => AdaptiveDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!failed && _showsAttachment(message))
              MediaAttachment(message: message, chatKey: chatKey),
            if (failed)
              Text(l10n.unableToDecrypt)
            else if (!hideUrl && body.isNotEmpty)
              SelectableText.rich(
                colorEmojiSpan(
                  message.body,
                  style: Theme.of(ctx).textTheme.bodyLarge,
                ),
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
