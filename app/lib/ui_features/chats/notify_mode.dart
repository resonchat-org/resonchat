// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/reloadable_builder.dart';

/// Icon for the current [ChatNotifyMode] (list row / settings tile).
IconData notifyModeIcon(ChatNotifyMode mode) => switch (mode) {
  ChatNotifyMode.never => Icons.notifications_off,
  ChatNotifyMode.highlights => Icons.notifications_paused,
  ChatNotifyMode.all => Icons.notifications_none,
};

/// Localized label for [mode].
String notifyModeLabel(AppLocalizations l10n, ChatNotifyMode mode) =>
    switch (mode) {
      ChatNotifyMode.all => l10n.notifyAllMessages,
      ChatNotifyMode.highlights => l10n.notifyOnlyWhenHighlighted,
      ChatNotifyMode.never => l10n.notifyNever,
    };

typedef NotifyPerson = ({String key, String nick, String? address});
typedef NotifySettings = ({ChatNotifyMode mode, Set<String> except});

Future<NotifySettings?> pickNotifySettings(
  BuildContext context,
  ChatNotifyMode current, {
  Set<String> except = const {},
  Future<List<NotifyPerson>> Function()? loadPeople,
}) async {
  if (loadPeople == null) {
    final mode = await pickOption(
      context,
      title: context.l10n.notificationSettings,
      current: current,
      options: const [ChatNotifyMode.all, ChatNotifyMode.never],
      label: (mode) => notifyModeLabel(context.l10n, mode),
      leading: (mode) => Icon(notifyModeIcon(mode)),
    );
    return mode == null ? null : (mode: mode, except: except);
  }
  return showAdaptivePanel<NotifySettings>(
    context: context,
    title: context.l10n.notificationSettings,
    builder: (_) => _NotifyModeSheet(current, except, loadPeople),
  );
}

class _NotifyModeSheet extends StatefulWidget {
  const _NotifyModeSheet(this.current, this.except, this.loadPeople);
  final ChatNotifyMode current;
  final Set<String> except;
  final Future<List<NotifyPerson>> Function() loadPeople;
  @override
  State<_NotifyModeSheet> createState() => _NotifyModeSheetState();
}

class _NotifyModeSheetState extends State<_NotifyModeSheet> {
  late ChatNotifyMode _mode = widget.current;
  late final _selected = {...widget.except};
  int _revision = 0;

  Future<List<NotifyPerson>> _load() async {
    final people = [...await widget.loadPeople()];
    people.sort((a, b) => a.nick.toLowerCase().compareTo(b.nick.toLowerCase()));
    final known = people.map((p) => p.key).toSet();
    for (final key in widget.except.difference(known)) {
      people.add((key: key, nick: key, address: null));
    }
    return people;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final exceptionsOn = _mode != ChatNotifyMode.all;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final mode in ChatNotifyMode.values)
          PickerOption(
            leading: Icon(notifyModeIcon(mode)),
            title: Text(notifyModeLabel(l10n, mode)),
            selected: mode == _mode,
            onTap: () => setState(() => _mode = mode),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            l10n.notifyStill,
            style: context.appText.sectionHeader.copyWith(
              color: exceptionsOn
                  ? tg.textSecondary
                  : tg.textSecondary.withValues(alpha: 0.38),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
          child: Text(
            l10n.notifyStillSummary,
            style: context.appText.helper.copyWith(
              color: exceptionsOn
                  ? tg.textSecondary
                  : tg.textSecondary.withValues(alpha: 0.38),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: ReloadableBuilder(
            load: _load,
            revision: _revision,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return TextButton(
                  onPressed: exceptionsOn
                      ? () => setState(() => _revision++)
                      : null,
                  child: Text(l10n.retry),
                );
              }
              final people = snapshot.data;
              if (people == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return ListView.builder(
                shrinkWrap: true,
                itemCount: people.length,
                itemBuilder: (context, i) {
                  final person = people[i];
                  final on = _selected.contains(person.key);
                  final address = person.address;
                  return CheckboxListTile(
                    dense: true,
                    value: on,
                    title: Text(
                      person.nick,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: address == null || address == person.nick
                        ? null
                        : Text(
                            address,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    onChanged: !exceptionsOn
                        ? null
                        : (v) {
                            setState(() {
                              if (v == true) {
                                _selected.add(person.key);
                              } else {
                                _selected.remove(person.key);
                              }
                            });
                          },
                  );
                },
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: FilledButton(
            onPressed: () =>
                Navigator.pop(context, (mode: _mode, except: _selected)),
            child: Text(l10n.save),
          ),
        ),
      ],
    );
  }
}
