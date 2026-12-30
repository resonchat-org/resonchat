// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/sticker_pack.dart';

/// The XEP's own example file hash, which is also a well-formed sha-256 value.
const exampleSha256 = StickerIntegrity(
  algorithm: 'sha-256',
  value: 'gw+6xdCgOcvCYSKuQNrXH33lV9NMzuDf/s0huByCDsY=',
);

/// SHA-1 of the word "hello", as an XEP-0084 avatar item id would be.
const exampleSha1 = StickerIntegrity(
  algorithm: 'sha-1',
  value: 'aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d',
);

/// The pack item id from XEP-0449 §4.6. Note it is a *truncated* hash, and the
/// parser must not have a length rule for it.
const examplePackItemId = 'EpRv28DHHzFrE4zd+xaNpVb4';

/// The pack URI from XEP-0449 §4.6, verbatim.
const examplePackUri =
    'xmpp:romeo@montague.lit?pubsub;action=retrieve;'
    'node=urn:xmpp:stickers:0;item=EpRv28DHHzFrE4zd%2BxaNpVb4';
