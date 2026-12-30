// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/voice_recorder.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/chat/media/voice_playback.dart';

Future<bool> previewVoice(
  BuildContext context,
  String chatKey,
  VoiceClip clip,
) async {
  final player = VoicePlaybackController();
  try {
    final send = await showAdaptiveForm<bool>(
      context: context,
      builder: (ctx) => AdaptiveDialog(
        title: Text(ctx.l10n.voicePreview),
        content: ListenableBuilder(
          listenable: player,
          builder: (_, _) {
            final state = player.state;
            return ListTile(
              leading: IconButton(
                onPressed: () => player.toggle(
                  id: 'preview',
                  chatKey: chatKey,
                  title: ctx.l10n.voicePreview,
                  loadSource: () async =>
                      VoiceSource.bytes(clip.bytes, mime: clip.mime),
                ),
                icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
              ),
              title: Text(
                '${state.position.inSeconds} / ${clip.duration.inSeconds} s',
              ),
              trailing: state.error == null
                  ? null
                  : const Icon(Icons.error_outline),
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.sendAction),
          ),
        ],
      ),
    );
    return send == true;
  } finally {
    await player.close();
    player.dispose();
  }
}
