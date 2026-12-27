// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/muc/muc.dart';

/// Maps XEP-0045 admin items into the application's occupant model.
List<Occupant>? parseMucAdminOccupants(XMLNode? result) =>
    mucAffiliationResult(result)
        ?.map(occupantFromAdminItem)
        .whereType<Occupant>()
        .toList();
