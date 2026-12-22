// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';

class InviteePicker extends StatelessWidget {
  const InviteePicker({
    super.key,
    required this.roster,
    required this.selected,
    required this.onChanged,
  });
  final List<Invitee> roster;
  final Set<String> selected;
  final ValueChanged<Set<String>>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (roster.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        Text(context.l10n.chooseParticipants, style: context.appText.helper),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: roster.length,
            itemBuilder: (context, i) {
              final c = roster[i];
              final on = selected.contains(c.jid);
              return CheckboxListTile(
                dense: true,
                value: on,
                title: Text(
                  c.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: c.label == c.jid
                    ? null
                    : Text(c.jid, maxLines: 1, overflow: TextOverflow.ellipsis),
                onChanged: onChanged == null
                    ? null
                    : (v) {
                        final next = {...selected};
                        if (v == true) {
                          next.add(c.jid);
                        } else {
                          next.remove(c.jid);
                        }
                        onChanged!(next);
                      },
              );
            },
          ),
        ),
      ],
    );
  }
}
