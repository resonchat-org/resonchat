// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Reply-quote display, following monocles chat.
//
// monocles does not keep a second copy of the quote for the card: the leading
// `>` block in the message body *is* the quote, and `inReplyTo` is only used
// for the author line. Doing the same here means a reply written by an older
// build — or by a client whose fallback offsets we never stored — still shows
// the right quote, and the bubble text never starts with the quote markers.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/muc/occupant_nick.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';
import 'package:resonchat/ui_features/chat/message/message_styling.dart';
import 'package:resonchat/ui_features/chat/message/quoted_transcript.dart';

enum QuoteKind { reply, forward, unlinked }

/// The shared, tappable part of a quote in the timeline and the composer.
class QuoteContent extends StatelessWidget {
  const QuoteContent({
    super.key,
    required this.colors,
    required this.author,
    required this.body,
    this.kind = QuoteKind.reply,
    this.onTap,
    this.selectable = false,
  });

  final BubbleColors colors;
  final String author;
  final String body;
  final QuoteKind kind;
  final VoidCallback? onTap;
  final bool selectable;

  bool get preview => kind != QuoteKind.unlinked;

  // A reply to a reply should preview the answer, not the earlier quotation.
  String _previewText(AppLocalizations l10n) {
    // A standalone forward may be the only copy of the text in this chat.
    if (kind == QuoteKind.forward) return body;
    final text = body.trim();
    final answer = splitLeadingQuote(text)?.body.trim();
    final snippet = answer == null || answer.isEmpty ? text : answer;
    return parseMergedTranscript(snippet) == null
        ? snippet
        : l10n.previewTranscript;
  }

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final l10n = context.l10n;
    final forwarded = kind == QuoteKind.forward;
    final label = forwarded ? l10n.forwardedLabel : l10n.reply;
    final title = author.isEmpty ? label : '$label $author';
    final style = type.bodyMedium!.copyWith(color: colors.bubbleMeta);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 10, 6),
          child: QuoteRail(
            color: colors.bubbleLink,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ColoredEmojiText(
                        forwarded || author.isEmpty ? title : author,
                        semanticsLabel: title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type.labelLarge?.copyWith(
                          color: colors.bubbleLink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      switch (kind) {
                        QuoteKind.reply => Icons.reply_rounded,
                        QuoteKind.forward => Icons.forward_rounded,
                        QuoteKind.unlinked => Icons.format_quote_rounded,
                      },
                      size: 16,
                      color: colors.bubbleLink,
                    ),
                  ],
                ),
                if (body.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  if (preview)
                    ColoredEmojiText(
                      _previewText(l10n),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    )
                  else
                    LinkifiedText(
                      text: body,
                      style: style,
                      selectable: selectable,
                      linkStyle: colors.linkStyle(style),
                      quoteColor: colors.bubbleMeta,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The body split into the reply's own text and its leading quote.
class ReplyBodySplit {
  const ReplyBodySplit({required this.body, required this.quote});

  /// The reply text, with the quote block removed.
  final String body;

  /// The quoted text, with the `> ` markers removed.
  final String quote;
}

final _blankLines = RegExp(r'^(?:[ \t]*\r?\n)+');

/// Splits a leading `>` or `»` quote block off [body].
///
/// Null when the body does not start with a quote, so callers can fall back to
/// the quote stored on the row.
ReplyBodySplit? splitLeadingQuote(String body) {
  final block = QuoteBlock.leading(body);
  if (block == null) return null;
  return ReplyBodySplit(
    body: body.substring(block.end).replaceFirst(_blankLines, ''),
    quote: block.unquote().trim(),
  );
}

/// What one reply should show: bubble text, quote text, and quote author.
class ReplyPresentation {
  const ReplyPresentation({
    required this.body,
    required this.quote,
    required this.author,
  });

  final String body;
  final String quote;
  final String author;
}

/// Resolves one reply for display, using [quoted] when it is in the list.
///
/// [quoted] is the message `replyTo` points at. When it is missing (MAM gap,
/// retraction, a very old row) the quote stored on the reply stands in, which
/// is the one thing monocles cannot do — it only has the live target.
ReplyPresentation replyPresentation(
  ChatMessage message, {
  required ChatMessage? quoted,
  required bool isGroup,
  required String peerName,
  required String selfLabel,
}) {
  // A public reply must not synthesize a quote from an unrelated room PM
  // just because an occupant supplied a matching sender-chosen stanza ID.
  if (quoted?.privateRecipient != message.privateRecipient) quoted = null;
  if (message.replyTo.isEmpty) {
    // Some clients send only the quoted text and an answer. The sender of
    // that message doesn't tell us who wrote the quoted text.
    final body = message.body;
    if (message.incoming &&
        !message.isPoll &&
        (body.startsWith('> ') || body.startsWith('» '))) {
      final split = splitLeadingQuote(body);
      if (split != null &&
          split.quote.isNotEmpty &&
          split.body.trim().isNotEmpty) {
        return ReplyPresentation(
          body: split.body,
          quote: split.quote,
          author: '',
        );
      }
    }
    return ReplyPresentation(
      body: body,
      quote: message.replyBody.trim(),
      author: '',
    );
  }

  final split = splitLeadingQuote(message.body);
  var quote = split?.quote ?? '';

  // Prefer the quote that actually travelled with the reply. The stored copy
  // is usually that same text; fall back to it when there was no `>` block.
  if (quote.isEmpty) quote = message.replyBody.trim();

  // The old build stored the reply text in `replyBody` and left the quote in
  // the body. After the split above the quote is already right. When neither
  // source has a quote, the target's current text is the best remaining
  // answer (and matches monocles).
  if (quote.isEmpty || quote == message.body.trim()) {
    final targetBody = quoted == null || quoted.retracted
        ? ''
        : quoted.body.trim();
    if (targetBody.isNotEmpty) quote = targetBody;
  }

  return ReplyPresentation(
    body: split?.body ?? message.body,
    quote: quote,
    author: replyAuthorLabel(
      isGroup: isGroup,
      peerName: peerName,
      selfLabel: selfLabel,
      quotedIncoming: quoted?.incoming,
      quotedSender: quoted?.sender ?? '',
      storedAuthor: message.replyAuthor,
    ),
  );
}

/// Author line for a reply card.
///
/// monocles shows the quoted message's display name, not the person who sent
/// the reply. [quotedIncoming] is null when that message is not in the list;
/// then only a stored nickname is usable — a stored bare JID is not a name and
/// is left out.
String replyAuthorLabel({
  required bool isGroup,
  required String peerName,
  required String selfLabel,
  bool? quotedIncoming,
  String quotedSender = '',
  String storedAuthor = '',
}) {
  if (quotedIncoming != null) {
    if (!quotedIncoming) return selfLabel;
    if (isGroup) return occupantNick(quotedSender) ?? quotedSender;
    return _oneToOneName(peerName);
  }

  final stored = storedAuthor.trim();
  if (stored.isEmpty) return '';
  if (stored == 'me' || stored.toLowerCase() == 'you') return selfLabel;
  if (isGroup) return occupantNick(stored) ?? stored;
  // A 1:1 quote is either the peer or us; a raw JID names neither usefully.
  return stored.contains('@') ? '' : stored;
}

/// monocles' 1:1 fallback is the JID's local part, never the full address.
String _oneToOneName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return '';
  final at = trimmed.indexOf('@');
  return at > 0 ? trimmed.substring(0, at) : trimmed;
}
