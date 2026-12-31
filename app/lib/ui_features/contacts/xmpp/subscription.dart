// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/contacts.dart';

extension SubscriptionPresentation on ContactState {
  String summary(AppLocalizations l10n) => switch (subscription) {
    'both' => l10n.subscriptionMutual,
    'to' => asked ? l10n.subscriptionBannerToAsked : l10n.subscriptionBannerTo,
    'from' =>
      asked ? l10n.subscriptionBannerFromAsked : l10n.subscriptionBannerFrom,
    'none' => asked ? l10n.subscriptionPending : l10n.subscriptionNone,
    _ => l10n.subscriptionBannerOther(subscription),
  };
}
