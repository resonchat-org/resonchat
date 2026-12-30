// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared types for Linux host-CLI probes (no dart:io — safe for web stubs).

/// Stop the active recording and return its output path.
typedef StopCapture = Future<String?> Function();

/// Thrown when a required host CLI is absent. The calling action reports the missing tool.
class MissingLinuxCli implements Exception {
  MissingLinuxCli(this.tools);

  final List<String> tools;

  String get toolsJoined => tools.join(', ');

  @override
  String toString() => 'MissingLinuxCli($toolsJoined)';
}

/// Result of a system-mic soft-mute probe.
///
/// [muted] `true` → block recording; `false` → OK; `null` → skip check.
/// Report names in [missingCli] as a warning; recording may still start.
class MicMuteProbe {
  const MicMuteProbe({this.muted, this.missingCli = const []});

  final bool? muted;
  final List<String> missingCli;
}
