// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Web / non-IO stub — custom chat backgrounds are native-only.

import 'dart:typed_data';

Future<String?> resolveChatBackground(String chatJid) async => null;

Future<Uint8List?> readChatBackground(String chatJid) async => null;

Future<String?> saveChatBackground(String chatJid, Uint8List raw) async => null;

Future<void> deleteChatBackground(String chatJid) async {}
