// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show VCard4;

import 'package:resonchat/protocols/xmpp/roster/vcard.dart';

/// Reads public XEP-0292 fields and fills gaps from the legacy contact card.
VCard mergeVCard4(VCard4 card, VCard? legacy) {
  String? field(String name, [String kind = 'text']) {
    for (final raw in card.values(name, kind)) {
      final clean = name == 'note'
          ? sanitiseVCardText(raw)
          : sanitiseVCardLine(raw);
      if (clean != null) return clean;
    }
    return null;
  }

  final address = PostalAddress(
    poBox: field('adr', 'pobox'),
    extended: field('adr', 'ext'),
    street: field('adr', 'street'),
    locality: field('adr', 'locality'),
    region: field('adr', 'region'),
    postalCode: field('adr', 'code'),
    country: field('adr', 'country'),
  );
  final name = StructuredName(
    given: field('n', 'given'),
    family: field('n', 'surname'),
    prefix: field('n', 'prefix'),
    additional: field('n', 'additional'),
    suffix: field('n', 'suffix'),
  );
  return VCard(
    formattedName: field('fn') ?? legacy?.formattedName,
    structuredName: name.isEmpty ? legacy?.structuredName : name,
    nickname: field('nickname') ?? legacy?.nickname,
    organisation: field('org') ?? legacy?.organisation,
    jobTitle: field('title') ?? legacy?.jobTitle,
    role: field('role') ?? legacy?.role,
    url: field('url', 'uri') ?? legacy?.url,
    address: address.isEmpty ? legacy?.address : address,
    phone: field('tel', 'uri') ?? field('tel') ?? legacy?.phone,
    email: field('email') ?? legacy?.email,
    birthday:
        field('bday', 'date') ??
        field('bday', 'date-and-or-time') ??
        field('bday') ??
        legacy?.birthday,
    note: field('note') ?? legacy?.note,
    status: legacy?.status,
    timeZone: card.timeZones
        .map(sanitiseVCardLine)
        .whereType<String>()
        .firstOrNull,
    photo: legacy?.photo,
  );
}
