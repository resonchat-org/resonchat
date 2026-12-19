// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Plain-text conversation export (Telegram "Export chat history", monocles
// readable logs). The caller warns that the result is an unencrypted file.

import 'package:resonchat/domain/messaging/timeline.dart';

String _two(int v) => v.toString().padLeft(2, '0');

String formatExportStamp(DateTime t) {
  final l = t.toLocal();
  return '${l.year}-${_two(l.month)}-${_two(l.day)} '
      '${_two(l.hour)}:${_two(l.minute)}:${_two(l.second)}';
}

/// Renders [messages] in order as readable plain text.
String formatChatExport({
  required String title,
  required String peer,
  required List<ChatMessage> messages,
  DateTime? exportedAt,
}) {
  final out = StringBuffer()
    ..writeln('ResonChat conversation export')
    ..writeln('Chat: $title')
    ..writeln('Peer: $peer')
    ..writeln('Exported: ${formatExportStamp(exportedAt ?? DateTime.now())}')
    ..writeln('Messages: ${messages.length}')
    ..writeln();
  for (final m in messages) {
    final who = m.incoming ? 'Them' : 'Me';
    final flags = <String>[
      if (m.editedAt != null) 'edited',
      if (!m.security.plaintext) m.security.label,
    ];
    out.write('[${formatExportStamp(m.timestamp)}] $who');
    if (flags.isNotEmpty) out.write(' (${flags.join(', ')})');
    out.writeln(':');
    if (m.retracted) {
      out.writeln('[message deleted]');
    } else if (m.body.trim().isNotEmpty) {
      out.writeln(m.body);
    } else if (m.mediaName.isNotEmpty) {
      out.writeln('[file: ${m.mediaName}]');
    } else if (m.mediaUrl.isNotEmpty) {
      out.writeln(m.mediaUrl);
    } else {
      out.writeln('[empty message]');
    }
    if (!m.retracted && m.mediaUrl.isNotEmpty && m.body.trim().isNotEmpty) {
      out.writeln(
        'Attachment: ${m.mediaName.isNotEmpty ? m.mediaName : m.mediaUrl}',
      );
      out.writeln(m.mediaUrl);
    }
    out.writeln();
  }
  return out.toString();
}
