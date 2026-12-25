// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:resonchat/domain/messaging/location.dart';

/// Only messages taken from the composer own a draft to clear or restore.
typedef ComposerSubmission = ({String body, String? draft});

class ChatComposer extends TextEditingController {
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
