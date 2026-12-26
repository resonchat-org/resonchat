// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Occupant nick from a stored sender (`room@server/nick` or bare nick).
String? occupantNick(String sender) {
  if (sender.isEmpty || sender == 'me') return null;
  final slash = sender.indexOf('/');
  if (slash >= 0 && slash + 1 < sender.length) {
    return sender.substring(slash + 1);
  }
  return sender;
}
