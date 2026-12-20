// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';

void main() {
  test('conversation keys preserve opaque addresses', () {
    const key = 'a\x1fChat/Case:Server';
    expect(ChatRef.tryParse(key)!.key, key);
    expect(ChatRef.tryParse(key)!.conversationId, 'Chat/Case:Server');
    expect(ChatRef.tryParse('missing-account'), isNull);
  });
}
