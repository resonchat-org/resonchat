// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:cross_file/cross_file.dart';

/// Origin of content waiting for the composer.
///
/// Ordinary single-target Android shares can append to a draft. A link or a
/// multi-target XMPP share must not combine two different user intents.
enum SharedDraftSource {
  share,
  xmppUri,
  xmppShare;

  bool get requiresEmptyComposer => this != share;
}

@immutable
class SharedDraft {
  const SharedDraft({
    required this.key,
    required this.text,
    required this.files,
    this.source = SharedDraftSource.share,
  });

  final String key;
  final String text;
  final List<XFile> files;
  final SharedDraftSource source;
}

/// Draft content waiting for the destination chat to mount.
///
/// The value is intentionally process-local. It is only a hand-off between an
/// external input handler and the composer; persisted drafts remain owned by
/// the chat view model.
final sharedDraft = ValueNotifier<SharedDraft?>(null);

/// Keep the first hand-off until the composer takes it or its session ends.
void queueSharedDraft(SharedDraft draft, {required Stream<void> invalidateOn}) {
  if (sharedDraft.value != null) return;
  void discard() {
    if (identical(sharedDraft.value, draft)) sharedDraft.value = null;
  }

  final subscription = invalidateOn.listen((_) => discard(), onDone: discard);
  void onChanged() {
    if (identical(sharedDraft.value, draft)) return;
    sharedDraft.removeListener(onChanged);
    unawaited(subscription.cancel());
  }

  sharedDraft.addListener(onChanged);
  sharedDraft.value = draft;
}
