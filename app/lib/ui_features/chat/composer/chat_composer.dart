// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

/// Only messages taken from the composer own a draft to clear or restore.
typedef ComposerSubmission = ({String body, String? draft});

class ChatComposer extends TextEditingController {
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    // Use the same text and emoji fonts as the transcript. Keep Flutter's
    // composing underline and UTF-16 offsets while an IME is active.
    if (!withComposing || !value.isComposingRangeValid) {
      return colorEmojiSpan(text, style: style);
    }
    final range = value.composing;
    final composing = (style ?? const TextStyle()).copyWith(
      decoration: TextDecoration.underline,
    );
    return TextSpan(
      style: style,
      children: [
        ...colorEmojiSpans(range.textBefore(text), style: style),
        ...colorEmojiSpans(range.textInside(text), style: composing),
        ...colorEmojiSpans(range.textAfter(text), style: style),
      ],
    );
  }

  void insert(String content) {
    final range = selection;
    final start = range.isValid ? range.start : text.length;
    value = TextEditingValue(
      text: text.replaceRange(
        start,
        range.isValid ? range.end : start,
        content,
      ),
      selection: TextSelection.collapsed(offset: start + content.length),
    );
  }

  ComposerSubmission? takeMessage({GeoPoint? location}) {
    if (location != null) return (body: location.toGeoUri(), draft: null);
    final draft = text;
    if (draft.trim().isEmpty) return null;
    clear();
    return (body: draft, draft: draft);
  }
}
