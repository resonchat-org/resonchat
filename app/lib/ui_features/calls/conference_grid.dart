// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/webrtc/conference.dart';

class ConferenceGrid extends StatelessWidget {
  const ConferenceGrid(this.people, {super.key});
  final List<CallParticipant> people;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final columns = math
          .sqrt(people.length * bounds.maxWidth / math.max(1, bounds.maxHeight))
          .round()
          .clamp(
            1,
            math
                .max(1, (bounds.maxWidth / 155).floor())
                .clamp(1, people.length),
          );
      final rows = (people.length / columns).ceil();
      return GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 6,
          mainAxisSpacing: 6,
          mainAxisExtent: math.max(
            120,
            (bounds.maxHeight - 16 - 6 * (rows - 1)) / rows,
          ),
        ),
        itemCount: people.length,
        itemBuilder: (context, i) {
          final person = people[i];
          final colors = Theme.of(context).colorScheme;
          final video = person.video;
          return Container(
            key: ValueKey(person.identity),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: person.speaking ? colors.primary : Colors.transparent,
                width: 3,
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (video != null)
                  lk.VideoTrackRenderer(video, key: ObjectKey(video))
                else
                  const Center(child: Icon(Icons.person, size: 50)),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    margin: const EdgeInsets.all(8),
                    padding: const EdgeInsets.symmetric(
                      vertical: 5,
                      horizontal: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          person.muted ? Icons.mic_off : Icons.mic,
                          size: 16,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            person.local ? context.l10n.callSelf : person.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}
