// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:livekit_client/livekit_client.dart' as lk;

/// Only render devices authenticated by the signalling layer.
typedef CallParticipant = ({
  String identity,
  String name,
  bool local,
  bool speaking,
  bool muted,
  lk.VideoTrack? video,
});

abstract interface class Conference {
  bool get group;
  void background(bool value);
  bool get cameraEnabled;
  bool get cameraUnavailable;
  List<CallParticipant> get participants;
  Future<void> setCamera(bool enabled);
  Future<void> flipCamera();
}
