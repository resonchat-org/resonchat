// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

class SaveCancelled implements Exception {
  const SaveCancelled();
}

/// Use the sandbox extension from NSSavePanel for just this destination.
/// Only the path crosses the channel, even for very large video attachments.
Future<String> macSaveDestination(String fileName) async {
  const channel = MethodChannel('org.resonchat.resonchat/files');
  final path = await channel.invokeMethod<String>('saveDestination', fileName);
  if (path == null) throw const SaveCancelled();
  return path;
}
