// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_core/navigation/shared_draft.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';

void main() {
  test(
    'XMPP prefill never clears a private destination or combines link intents',
    () {
      const empty = ChatUiState();
      const pm = (room: 'room@example.org', nick: 'Alice', identity: 'id:a');
      final active = empty.copyWith(privateRecipient: pm);
      bool accepts(
        ChatUiState state, {
        bool link = true,
        bool text = false,
        bool reply = false,
        bool edit = false,
        bool thread = false,
        bool selection = false,
      }) => state.acceptsXmppPrefill(
        requiresEmptyComposer: link,
        hasText: text,
        replying: reply,
        editing: edit,
        threaded: thread,
        selecting: selection,
      );
      expect(accepts(empty), isTrue);
      expect(accepts(active), isFalse);
      expect(accepts(active, link: false), isFalse);
      expect(accepts(empty, text: true), isFalse);
      for (final link in [true, false]) {
        expect(accepts(empty, reply: true, link: link), isFalse);
        expect(accepts(empty, edit: true, link: link), isFalse);
        expect(accepts(empty, thread: true, link: link), isFalse);
        expect(accepts(empty, selection: true, link: link), isFalse);
        expect(accepts(empty.copyWith(pickingFile: true), link: link), isFalse);
        for (final phase in ComposerSendPhase.values.skip(1)) {
          expect(
            accepts(empty.copyWith(sendPhase: phase), link: link),
            isFalse,
          );
        }
      }
      expect(accepts(empty, link: false, text: true), isTrue);
      expect(
        active
            .copyWith(sendPhase: ComposerSendPhase.preparing)
            .privateRecipient,
        pm,
      );
    },
  );

  test('covered route releases only the original XMPP hand-off', () {
    addTearDown(() => sharedDraft.value = null);
    for (final source in SharedDraftSource.values) {
      SharedDraft draft(String key) =>
          SharedDraft(key: key, text: 'body', files: const [], source: source);
      final pending = draft('target');
      for (final key in ['other-account', 'target']) {
        final next = draft(key);
        sharedDraft.value = next;
        expect(takeComposerPrefill(pending, current: false), isNull);
        expect(sharedDraft.value, same(next));
      }
      sharedDraft.value = pending;
      expect(takeComposerPrefill(pending, current: false), isNull);
      expect(
        sharedDraft.value,
        source == SharedDraftSource.share ? same(pending) : isNull,
      );
      sharedDraft.value = pending;
      expect(takeComposerPrefill(pending, current: true), same(pending));
      expect(sharedDraft.value, isNull);
    }
  });
}
