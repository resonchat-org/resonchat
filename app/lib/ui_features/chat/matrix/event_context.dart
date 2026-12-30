// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/widgets/reloadable_builder.dart';

Future<void> showEventContext(
  BuildContext context,
  MatrixTimeline timeline,
  String anchor,
) async {
  final target = GlobalKey();
  await showAdaptivePanel<void>(
    context: context,
    size: FormSize.large,
    title: context.l10n.messages,
    scrollable: false,
    builder: (context) => FractionallySizedBox(
      heightFactor: .8,
      child: ReloadableBuilder(
        load: () => timeline.contextFor(anchor),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final messages = snapshot.data;
          if (messages == null || !messages.any((m) => m.eventId == anchor)) {
            return Center(child: Text(context.l10n.matrixLinkMissing));
          }
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (target.currentContext case final ctx?) {
              Scrollable.ensureVisible(ctx, alignment: .5);
            }
          });
          return SingleChildScrollView(
            child: Column(
              children: [
                for (final m in messages)
                  ListTile(
                    key: m.eventId == anchor ? target : null,
                    selected: m.eventId == anchor,
                    selectedTileColor: Theme.of(context)
                        .colorScheme
                        .secondaryContainer,
                    title: Text(
                      '${m.sender}  ${m.timestamp.toLocal()}',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    subtitle: SelectableText(m.body),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );
}
