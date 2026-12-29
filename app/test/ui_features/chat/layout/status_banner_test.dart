// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_features/chat/layout/chat_status_banner.dart';

void main() {
  test('dismissed status stays hidden until the status text changes', () {
    final dismissal = PinnedStatusDismissal();
    expect(dismissal.isHidden(''), isFalse);
    expect(dismissal.isHidden('busy'), isFalse);
    dismissal.dismiss('busy');
    expect(dismissal.isHidden('busy'), isTrue);
    expect(dismissal.isHidden(' busy '), isTrue);
    expect(dismissal.isHidden('free now'), isFalse);
  });
}
