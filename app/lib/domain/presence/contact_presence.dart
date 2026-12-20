// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

/// One contact's aggregated availability for the UI.
class ContactPresence {
  const ContactPresence({required this.show, this.status, this.idleSince});

  final PresenceShow? show;
  final String? status;

  /// Most recent known activity, omitted while the contact is active.
  final DateTime? idleSince;
}
