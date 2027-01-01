// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:mime/mime.dart';

import 'package:resonchat/domain/messaging/sticker.dart';

enum PreviewKind {
  text,
  image,
  video,
  audio,
  file,
  sticker,
  retracted,
  decryptionFailed,
}

/// Keep the stream locale-independent and compare successive previews by value.
typedef MessagePreview = ({
  String text,
  PreviewKind kind,
  bool own,
  String senderName,
});

final _urlPrefix = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false);
final _webLink = RegExp(r'^https?://', caseSensitive: false);
final _separators = RegExp(r'[/\\]');
final _lineBreaks = RegExp(r'[\r\n\t]+');

String _fileName(String value) {
  final raw = value.trim();
  if (raw.isEmpty) return '';
  if (!_urlPrefix.hasMatch(raw)) return raw.split(_separators).last.trim();
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.scheme == 'mxc') return '';
  try {
    final segments = uri.pathSegments;
    if (segments.isEmpty) return '';
    return segments.last.split(_separators).last.trim();
  } on FormatException {
    return '';
  }
}

String attachmentDisplayName({
  required String mediaName,
  required String mediaUrl,
  required String body,
}) {
  // Some OOB senders put the original filename in the body and a
  // generated storage ID in the URL. Preserve a recognizable filename.
  final bodyIsName =
      mediaName.isEmpty &&
      mediaUrl.isNotEmpty &&
      !_separators.hasMatch(body) &&
      !_lineBreaks.hasMatch(body) &&
      lookupMimeType(body.trim()) != null;
  final declared = _fileName(bodyIsName ? body : mediaName);
  return (declared.isEmpty ? _fileName(mediaUrl) : declared).replaceAll(
    _lineBreaks,
    ' ',
  );
}

String attachmentMimeType(
  String declared,
  String name, {
  String fallback = '',
}) {
  final mime = declared.split(';').first.trim().toLowerCase();
  if (mime.isNotEmpty && mime != 'application/octet-stream') return mime;
  // Extension lookup defaults WebM to video, even for browser recordings.
  if (name.endsWith('.webm') && isVoiceRecordingName(name)) return 'audio/webm';
  return lookupMimeType(name) ?? lookupMimeType(fallback) ?? '';
}

// VoiceRecorder names clips with the capture time in milliseconds. Keep the
// short voice.m4a form, but not arbitrary tracks with a voice_ prefix.
final _recordedClip = RegExp(r'^voice_\d{13}\.(?:m4a|webm|wav)$');

bool isVoiceRecordingName(String name) =>
    name == 'voice.m4a' || _recordedClip.hasMatch(name);

/// XMPP can populate mediaUrl for an ordinary link without a file transfer.
bool isPlainMediaLink({
  required String mediaName,
  required String mediaUrl,
  required String mediaMime,
  required String inferredMime,
}) =>
    mediaName.isEmpty &&
    mediaMime.trim().isEmpty &&
    _webLink.hasMatch(mediaUrl) &&
    (inferredMime.isEmpty || inferredMime == 'text/html');

MessagePreview messagePreview({
  required String body,
  required bool own,
  String senderName = '',
  String mediaName = '',
  String mediaUrl = '',
  String mediaMime = '',
  PreviewKind? attachment,
  bool retracted = false,
  bool decryptionFailed = false,
}) {
  MessagePreview preview(PreviewKind kind, [String text = '']) => (
    kind: kind,
    text: text,
    own: own,
    senderName: own ? '' : senderName.replaceAll(_lineBreaks, ' ').trim(),
  );
  if (retracted) return preview(PreviewKind.retracted);
  if (decryptionFailed) return preview(PreviewKind.decryptionFailed);
  if (attachment == null &&
      mediaUrl.isEmpty &&
      mediaName.isEmpty &&
      mediaMime.isEmpty) {
    return preview(PreviewKind.text, body);
  }
  final sticker = StickerMessageMeta.parse(mediaName);
  if (attachment == PreviewKind.sticker || sticker != null) {
    final description = (sticker?.description ?? body).trim();
    return preview(
      PreviewKind.sticker,
      _urlPrefix.hasMatch(description) || description == '🖼'
          ? ''
          : description,
    );
  }
  final name = attachmentDisplayName(
    mediaName: mediaName,
    mediaUrl: mediaUrl,
    body: body,
  );
  final type = attachmentMimeType(mediaMime, name);
  if (attachment == null &&
      isPlainMediaLink(
        mediaName: mediaName,
        mediaUrl: mediaUrl,
        mediaMime: mediaMime,
        inferredMime: type,
      )) {
    return preview(PreviewKind.text, body);
  }
  final kind = switch (type.split('/').first) {
    'image' => PreviewKind.image,
    'audio' => PreviewKind.audio,
    'video' => PreviewKind.video,
    _ => PreviewKind.file,
  };
  return preview(
    attachment == null || attachment == PreviewKind.file ? kind : attachment,
    name,
  );
}
