// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/contacts.dart';
import 'package:resonchat/ui_features/contacts/xmpp/subscription.dart';

void main() {
  group('contact state is described honestly', () {
    test('only "both" counts as mutual', () {
      expect(
        const ContactState(subscription: 'both', asked: false).isMutual,
        isTrue,
      );
      for (final s in ['none', 'to', 'from']) {
        expect(
          ContactState(subscription: s, asked: false).isMutual,
          isFalse,
          reason: '$s is not mutual',
        );
      }
    });

    test('a pending request is stated as pending, not as a failure', () {
      final l10n = lookupAppLocalizations(const Locale('zh'));
      expect(
        const ContactState(subscription: 'from', asked: true).summary(l10n),
        l10n.subscriptionBannerFromAsked,
      );
      // RFC 6121: `from` means they are subscribed to us, so they see us.
      expect(
        const ContactState(subscription: 'from', asked: false).summary(l10n),
        l10n.subscriptionBannerFrom,
      );
      // `to` means we are subscribed to them, so we see them.
      expect(
        const ContactState(subscription: 'to', asked: false).summary(l10n),
        l10n.subscriptionBannerTo,
      );
      expect(
        const ContactState(subscription: 'none', asked: false).summary(l10n),
        l10n.subscriptionNone,
      );
    });
  });
}
