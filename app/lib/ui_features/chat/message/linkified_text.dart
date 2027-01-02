// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Renders [processMessageStyling] output (Gajim MessageWidget pipeline):
// fenced code, nested quotes, XEP-0393 spans, URI/JID links, emoji size.

import 'package:flutter/gestures.dart';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/notify_policy.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/xmpp/account_share_uri.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/emoji/emoji_body.dart';
import 'package:resonchat/ui_features/chat/message/code_snippet.dart';
import 'package:resonchat/ui_features/chat/message/message_styling.dart';
import 'package:resonchat/ui_features/chat/message/message_text_selection.dart';
import 'package:resonchat/ui_features/chat/xmpp/uri_actions.dart';
import 'package:resonchat/ui_features/contacts/matrix/matrix_link.dart';

/// A directional quote marker sized by its text, including wrapped lines.
class QuoteRail extends StatelessWidget {
  const QuoteRail({super.key, required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      PositionedDirectional(
        start: 0,
        width: 3,
        top: 0,
        bottom: 0,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: color,
            shape: const StadiumBorder(),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 11),
        child: child,
      ),
    ],
  );
}

/// Message body with Gajim-unified styling.
class LinkifiedText extends StatefulWidget {
  const LinkifiedText({
    super.key,
    required this.text,
    required this.style,
    this.selectable = false,
    this.highlightNicks = const [],
    this.mentionStyle,
    this.linkStyle,
    this.quoteColor,
  });

  final String text;
  final bool selectable;
  final TextStyle style;
  final Iterable<String> highlightNicks;
  final TextStyle? mentionStyle;
  final TextStyle? linkStyle;
  final Color? quoteColor;

  @override
  State<LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<LinkifiedText> {
  final List<TapGestureRecognizer> _recognizers = [];
  int? _cacheKey;
  List<Widget>? _children;

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _recognizerFor(String url) {
    final r = TapGestureRecognizer()
      ..onTap = () {
        if (!mounted) return;
        activateMessageLink(context, url);
      };
    _recognizers.add(r);
    return r;
  }

  @override
  Widget build(BuildContext context) {
    final linkStyle =
        widget.linkStyle ??
        widget.style.copyWith(
          color: Theme.of(context).colorScheme.primary,
          decoration: TextDecoration.underline,
          decorationColor: Theme.of(context).colorScheme.primary,
        );
    final quoteColor =
        widget.quoteColor ??
        widget.style.color?.withValues(alpha: 0.75) ??
        Theme.of(context).colorScheme.onSurfaceVariant;
    final key = Object.hash(
      widget.text,
      Object.hashAll(widget.highlightNicks),
      widget.style,
      widget.mentionStyle,
      linkStyle,
      quoteColor,
    );
    if (_children == null || _cacheKey != key) {
      for (final r in _recognizers) {
        r.dispose();
      }
      _recognizers.clear();
      _cacheKey = key;
      _children = buildStyledMessageWidgets(
        widget.text,
        style: widget.style,
        highlightNicks: widget.highlightNicks,
        mentionStyle: widget.mentionStyle,
        linkStyle: linkStyle,
        quoteColor: quoteColor,
        recognizerFor: _recognizerFor,
      );
    }
    final content = _children!.length == 1
        ? _children!.first
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: _children!,
          );
    return widget.selectable
        ? MessageTextSelection(key: ValueKey(widget.text), child: content)
        : content;
  }
}

/// Gajim `MessageWidget.add_with_styling` → widgets.
List<Widget> buildStyledMessageWidgets(
  String text, {
  required TextStyle style,
  required Iterable<String> highlightNicks,
  TextStyle? mentionStyle,
  required TextStyle linkStyle,
  required Color quoteColor,
  required TapGestureRecognizer Function(String url) recognizerFor,
}) {
  final result = processMessageStyling(text);
  return _widgetsForBlocks(
    result.blocks,
    style: style,
    highlightNicks: highlightNicks,
    mentionStyle: mentionStyle,
    linkStyle: linkStyle,
    quoteColor: quoteColor,
    recognizerFor: recognizerFor,
    quoteDepth: 0,
  );
}

List<Widget> _widgetsForBlocks(
  List<StyleBlock> blocks, {
  required TextStyle style,
  required Iterable<String> highlightNicks,
  TextStyle? mentionStyle,
  required TextStyle linkStyle,
  required Color quoteColor,
  required TapGestureRecognizer Function(String url) recognizerFor,
  required int quoteDepth,
}) {
  final widgets = <Widget>[];
  for (final block in blocks) {
    if (block is PlainBlock && block.text.isEmpty) continue;

    final Widget child;
    switch (block) {
      case PreBlock():
        final prepared = block.prepared;
        child = CodeSnippet(
          code: prepared.code,
          language: prepared.language,
          textStyle: quoteDepth > 0 ? style.copyWith(color: quoteColor) : style,
        );

      case QuoteBlock():
        final inner = _widgetsForBlocks(
          block.blocks,
          style: style,
          highlightNicks: highlightNicks,
          mentionStyle: mentionStyle,
          linkStyle: linkStyle,
          quoteColor: quoteColor,
          recognizerFor: recognizerFor,
          quoteDepth: quoteDepth + 1,
        );
        final quoted = inner.length == 1
            ? inner.first
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: inner,
              );
        child = QuoteRail(color: linkStyle.color ?? quoteColor, child: quoted);

      case PlainBlock():
        var plainStyle = quoteDepth > 0
            ? style.copyWith(color: quoteColor)
            : style;
        if (quoteDepth == 0 && isEmojiOnlyMessage(block.text)) {
          final base = plainStyle.fontSize ?? 15;
          plainStyle = plainStyle.copyWith(
            fontSize: base * emojiOnlyScale(block.text),
            height: 1.1,
          );
        }
        child = Text.rich(
          plainBlockSpan(
            block,
            style: plainStyle,
            highlightNicks: highlightNicks,
            mentionStyle: mentionStyle,
            linkStyle: linkStyle,
            recognizerFor: recognizerFor,
          ),
          // Long tokens (URLs) get ZWSP breaks in [plainBlockSpan]; clip any
          // remainder so the bubble never paints a yellow/black overflow.
          overflow: TextOverflow.clip,
        );
    }
    if (widgets.isNotEmpty) widgets.add(const SizedBox(height: 6));
    widgets.add(child);
  }
  return widgets.isEmpty ? [Text('', style: style)] : widgets;
}

/// Render one [PlainBlock] as a rich span (Gajim markers stay styled).
InlineSpan plainBlockSpan(
  PlainBlock block, {
  required TextStyle style,
  required Iterable<String> highlightNicks,
  TextStyle? mentionStyle,
  required TextStyle linkStyle,
  required TapGestureRecognizer Function(String url) recognizerFor,
}) {
  final text = block.text;
  if (text.isEmpty) return TextSpan(text: text, style: style);

  final mentionHits = <({int start, int end})>[];
  for (final name in highlightNicks.where((n) => n.trim().isNotEmpty)) {
    for (final m in nickHighlightPattern(name).allMatches(text)) {
      mentionHits.add((start: m.start, end: m.end));
    }
  }

  if (block.spans.isEmpty && block.uris.isEmpty && mentionHits.isEmpty) {
    return colorEmojiSpan(softBreakLongRuns(text), style: style);
  }

  final bounds = <int>{0, text.length};
  for (final s in block.spans) {
    bounds.add(s.start);
    bounds.add(s.end);
  }
  for (final u in block.uris) {
    bounds.add(u.start);
    bounds.add(u.end);
  }
  for (final h in mentionHits) {
    bounds.add(h.start);
    bounds.add(h.end);
  }
  final points = bounds.toList()..sort();

  final mentionResolved =
      mentionStyle ?? style.copyWith(fontWeight: FontWeight.w700);

  final children = <InlineSpan>[];
  for (var i = 0; i < points.length - 1; i++) {
    final a = points[i];
    final b = points[i + 1];
    if (a >= b) continue;
    final chunk = text.substring(a, b);

    var segStyle = style;
    for (final s in block.spans) {
      if (a >= s.start && b <= s.end) {
        segStyle = _styleForKind(s.kind, segStyle);
      }
    }

    // Display-only breaks; link targets stay the raw URL.
    final shown = softBreakLongRuns(chunk);

    final link = _linkCovering(block.uris, a, b);
    if (link != null) {
      final linkRunStyle = linkStyle.merge(
        TextStyle(
          fontWeight: segStyle.fontWeight,
          fontStyle: segStyle.fontStyle,
          decoration: TextDecoration.combine([
            if (segStyle.decoration != null &&
                segStyle.decoration != TextDecoration.none)
              segStyle.decoration!,
            TextDecoration.underline,
          ]),
          fontFamily: segStyle.fontFamily,
        ),
      );
      children.add(
        _emojiAwareSpan(
          shown,
          style: linkRunStyle,
          recognizer: recognizerFor(link.url),
        ),
      );
      continue;
    }

    final mentioned = mentionHits.any((h) => a >= h.start && b <= h.end);
    if (mentioned) {
      final mentionRunStyle = mentionResolved.merge(
        TextStyle(
          fontStyle: segStyle.fontStyle,
          decoration: segStyle.decoration,
          fontFamily: segStyle.fontFamily,
        ),
      );
      children.add(_emojiAwareSpan(shown, style: mentionRunStyle));
      continue;
    }

    children.add(colorEmojiSpan(shown, style: segStyle));
  }

  return TextSpan(style: style, children: children);
}

TextSpan _emojiAwareSpan(
  String text, {
  required TextStyle style,
  TapGestureRecognizer? recognizer,
}) {
  final span = colorEmojiSpan(text, style: style);
  if (recognizer == null) return span;
  if (span.text != null) {
    return TextSpan(
      text: span.text,
      style: span.style ?? style,
      recognizer: recognizer,
    );
  }
  return TextSpan(
    style: span.style ?? style,
    recognizer: recognizer,
    children: span.children,
  );
}

TextStyle _styleForKind(StyleKind kind, TextStyle base) => switch (kind) {
  StyleKind.strong => base.copyWith(fontWeight: FontWeight.w700),
  StyleKind.emphasis => base.copyWith(fontStyle: FontStyle.italic),
  StyleKind.strike => base.copyWith(decoration: TextDecoration.lineThrough),
  StyleKind.pre => base.copyWith(
    fontFamily: 'monospace',
    fontFamilyFallback: const [
      'Courier',
      'Courier New',
      'Menlo',
      'Monaco',
      'Consolas',
    ],
  ),
};

StyleLink? _linkCovering(List<StyleLink> links, int a, int b) {
  for (final l in links) {
    if (a >= l.start && b <= l.end) return l;
  }
  return null;
}

/// Zero-width break opportunities in long runs (URLs, tokens). Not used for
/// fenced code — that lives in [CodeSnippet] with horizontal scroll.
String softBreakLongRuns(String text, {int every = 24}) {
  if (text.length < every) return text;
  final out = StringBuffer();
  var run = 0;
  for (final c in text.characters) {
    out.write(c);
    if (c == '\n' || c == '\r' || c == '\t' || c == ' ' || c == '\u200B') {
      run = 0;
      continue;
    }
    run++;
    if (run >= every) {
      out.write('\u200B');
      run = 0;
    }
  }
  return out.toString();
}

/// Builds spans with link taps (and optional IM styles via full pipeline).
InlineSpan linkAwareSpan(
  String text, {
  required TextStyle style,
  required Iterable<String> highlightNicks,
  TextStyle? mentionStyle,
  TextStyle? linkStyle,
  required TapGestureRecognizer Function(String url) recognizerFor,
}) {
  final result = processMessageStyling(text);
  final plain = result.blocks.whereType<PlainBlock>();
  if (plain.length == 1 && result.blocks.length == 1) {
    return plainBlockSpan(
      plain.first,
      style: style,
      highlightNicks: highlightNicks,
      mentionStyle: mentionStyle,
      linkStyle:
          linkStyle ?? style.copyWith(decoration: TextDecoration.underline),
      recognizerFor: recognizerFor,
    );
  }
  // Multi-block: flatten text with links only for callers that need a span.
  return plainBlockSpan(
    PlainBlock(start: 0, end: text.length, text: text, uris: processUris(text)),
    style: style,
    highlightNicks: highlightNicks,
    mentionStyle: mentionStyle,
    linkStyle:
        linkStyle ?? style.copyWith(decoration: TextDecoration.underline),
    recognizerFor: recognizerFor,
  );
}

/// Handle Matrix and XMPP links in-app and launch other supported URLs externally.
Future<void> activateMessageLink(BuildContext context, String raw) async {
  if (parseMatrixLink(raw) case final link?) {
    return openMatrixLink(context, link);
  }
  final xmpp = parseXmppLink(raw);
  if (xmpp != null) {
    final key = accountHub.visibility.openChatKey;
    final id = ChatRef.tryParse(key)?.accountId;
    final origin = id == null ? null : accountHub.xmppSession(id);
    await handleXmppUri(context, xmpp, accountId: origin?.account.id);
    return;
  }

  var href = raw;
  if (href.toLowerCase().startsWith('www.')) {
    href = 'https://$href';
  }
  final uri = Uri.tryParse(href);
  if (uri == null || uri.scheme.isEmpty) return;

  const launchable = {'http', 'https', 'mailto', 'ftp', 'ftps', 'geo', 'tel'};
  if (!launchable.contains(uri.scheme.toLowerCase())) return;
  if ((uri.scheme == 'http' || uri.scheme == 'https') && !uri.hasAuthority) {
    return;
  }

  final l10n = context.l10n;
  try {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      AppNotice.of(context).error(l10n.linkOpenFailed);
    }
  } catch (_) {
    if (context.mounted) {
      AppNotice.of(context).error(l10n.linkOpenFailed);
    }
  }
}
