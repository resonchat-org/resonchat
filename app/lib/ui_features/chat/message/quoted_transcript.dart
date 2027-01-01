// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Quoted transcript for multi-select copy / forward: Gajim-style header
// (time + sender), `> `-prefixed bodies, consecutive same-sender messages
// within [mergeWindow] merged under one header when uninterrupted.
//
// Default window matches Conversations `Config.MESSAGE_MERGE_WINDOW` (90s).

/// Conversations `Config.MESSAGE_MERGE_WINDOW` — also used for transcript chrome.
const Duration kMessageMergeWindow = Duration(milliseconds: 90000);

/// One message ready for [formatQuotedTranscript].
class QuotedTranscriptItem {
  const QuotedTranscriptItem({
    required this.id,
    required this.body,
    required this.timestamp,
    required this.senderKey,
    required this.senderLabel,
  });

  /// Stable sort tie-breaker (e.g. stanza id).
  final String id;
  final String body;
  final DateTime timestamp;

  /// Identity for merge (same person).
  final String senderKey;

  /// Display name in the header.
  final String senderLabel;
}

/// Formats [items] as a quoted transcript (copy clipboard / forward body).
///
/// Sorted by timestamp (then [QuotedTranscriptItem.id]) so merges stay
/// chronological regardless of pick order.
String formatQuotedTranscript(
  Iterable<QuotedTranscriptItem> items, {
  Duration mergeWindow = kMessageMergeWindow,
  String Function(DateTime time)? formatTimestamp,
}) {
  final formatTime = formatTimestamp ?? _defaultTimestamp;
  final list = items.where((m) => m.body.trim().isNotEmpty).toList()
    ..sort((a, b) {
      final byTime = a.timestamp.compareTo(b.timestamp);
      if (byTime != 0) return byTime;
      return a.id.compareTo(b.id);
    });
  if (list.isEmpty) return '';

  final buf = StringBuffer();
  String? lastKey;
  DateTime? lastTime;

  for (final m in list) {
    // A forwarded transcript needs its own header, even between two messages
    // from the same sender. Otherwise its first or last line absorbs a neighbour.
    final nested = parseMergedTranscript(m.body) != null;
    final merge =
        !nested &&
        lastKey != null &&
        m.senderKey == lastKey &&
        lastTime != null &&
        !m.timestamp.difference(lastTime).isNegative &&
        m.timestamp.difference(lastTime) <= mergeWindow;

    if (!merge) {
      if (buf.isNotEmpty) buf.writeln();
      buf.writeln('${formatTime(m.timestamp)} - ${m.senderLabel}:');
    }
    buf.write(quoteMessageBody(m.body));
    lastKey = nested ? null : m.senderKey;
    lastTime = m.timestamp;
  }

  return buf.toString().trimRight();
}

/// One header can cover several messages, or one multiline message. The
/// sender's timestamp has no time zone; display it as written.
class QuotedTranscriptGroup {
  QuotedTranscriptGroup._(this.timestamp, this.sender, this.body);

  final String timestamp;
  final String sender;
  final String body;

  // Look only one level ahead for visible rows, not through the whole tree.
  late final List<QuotedTranscriptGroup>? nested = parseMergedTranscript(body);
}

final _transcriptHeader = RegExp(
  r'^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}) - (.+):\r?\n',
);

/// Recognize only a complete [formatQuotedTranscript] body. Both protocols
/// send plain text, so never hide a partial match or an ordinary single quote.
List<QuotedTranscriptGroup>? parseMergedTranscript(String text) {
  if (!_transcriptHeader.hasMatch(text)) return null;
  final groups = <QuotedTranscriptGroup>[];
  for (final section in text.replaceAll('\r\n', '\n').split('\n\n')) {
    final header = _transcriptHeader.firstMatch(section);
    if (header == null || header[2]!.trim().isEmpty) return null;
    // Reject normalized dates (e.g. February 30) without applying local DST.
    final stamp = header[1]!;
    final parsed = DateTime.tryParse('${stamp}Z');
    if (parsed == null || _timestamp(parsed) != stamp) return null;
    final lines = section.substring(header.end).split('\n');
    final body = <String>[];
    for (final line in lines) {
      if (!line.startsWith('> ')) return null;
      body.add(line.substring(2));
    }
    final content = body.join('\n');
    if (content.trim().isEmpty) return null;
    groups.add(QuotedTranscriptGroup._(stamp, header[2]!, content));
  }
  // Multiple selected messages can share one header within the merge window.
  if (groups.length == 1 && !groups.single.body.trim().contains('\n')) {
    return null;
  }
  return groups;
}

/// Gajim `quote_text`: each line of [body] prefixed with `> `.
String quoteMessageBody(String body) {
  final trimmed = body.trimRight();
  if (trimmed.isEmpty) return '';
  final lines = trimmed.split('\n');
  final buf = StringBuffer();
  for (final line in lines) {
    buf.writeln('> $line');
  }
  return buf.toString();
}

String _defaultTimestamp(DateTime time) => _timestamp(time.toLocal());

String _timestamp(DateTime local) {
  final y = local.year.toString().padLeft(4, '0');
  final mo = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final h = local.hour.toString().padLeft(2, '0');
  final mi = local.minute.toString().padLeft(2, '0');
  return '$y-$mo-$d $h:$mi';
}
