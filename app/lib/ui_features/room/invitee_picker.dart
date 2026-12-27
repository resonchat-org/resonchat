// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';

class InviteePicker extends ConsumerStatefulWidget {
  const InviteePicker({
    super.key,
    required this.accountId,
    required this.matrix,
    required this.excluded,
    required this.enabled,
    required this.onChanged,
  });
  final String accountId;
  final bool matrix;
  final Set<String> excluded;
  final bool enabled;

  /// Null while an address still needs confirmation.
  final ValueChanged<List<String>?> onChanged;

  @override
  ConsumerState<InviteePicker> createState() => _InviteePickerState();
}

class _InviteePickerState extends ConsumerState<InviteePicker> {
  final _input = TextEditingController();
  final _selected = <String>{};
  late final _roster = ref.read(roomSetupProvider).invitees(widget.accountId);
  bool _invalid = false;
  bool _pending = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  String _key(String id) => widget.matrix ? id : id.toLowerCase();

  void _changed() {
    setState(() => _invalid = false);
    _pending = _input.text.trim().isNotEmpty;
    widget.onChanged(_pending ? null : _selected.toList());
  }

  void _confirm() {
    final raw = _input.text.trim();
    if (raw.isEmpty || !widget.enabled) return;
    final id = widget.matrix
        ? (MatrixConfig.validUserId(raw) ? raw : null)
        : completeJidCandidate(raw);
    if (id == null || widget.excluded.map(_key).contains(_key(id))) {
      setState(() => _invalid = true);
      return;
    }
    _input.clear();
    _selected.add(_key(id));
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FutureBuilder<List<Invitee>>(
      future: _roster,
      builder: (context, snapshot) {
        final excluded = widget.excluded.map(_key).toSet();
        final contacts = {
          for (final c in snapshot.data ?? const <Invitee>[])
            if (!excluded.contains(_key(c.jid))) _key(c.jid): c.label,
        };
        final available = contacts.keys
            .where((id) => !_selected.contains(id))
            .toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Text(l.chooseParticipants, style: context.appText.helper),
            if (_selected.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 144),
                child: SingleChildScrollView(
                  primary: false,
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final id in _selected)
                        Tooltip(
                          message: id,
                          child: InputChip(
                            label: Text(
                              contacts[id] ?? id,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onDeleted: !widget.enabled
                                ? null
                                : () {
                                    _selected.remove(id);
                                    _changed();
                                  },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _input,
              enabled: widget.enabled,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                hintText: widget.matrix ? l.matrixIdHint : l.jidHint,
                errorText: !_invalid
                    ? null
                    : widget.matrix
                    ? l.matrixInvalidId
                    : l.invalidJid,
                errorMaxLines: 3,
                suffixIcon: IconButton(
                  tooltip: l.confirmAction,
                  onPressed: widget.enabled ? _confirm : null,
                  icon: const Icon(Icons.add),
                ),
              ),
              onChanged: (value) {
                if (_invalid || _pending != value.trim().isNotEmpty) _changed();
              },
              onSubmitted: (_) => _confirm(),
            ),
            if (available.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.builder(
                  primary: false,
                  shrinkWrap: true,
                  itemCount: available.length,
                  itemBuilder: (context, i) {
                    final id = available[i];
                    final label = contacts[id]!;
                    return ListTile(
                      dense: true,
                      title: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: label == id
                          ? null
                          : Text(
                              id,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: const Icon(Icons.add, size: 18),
                      onTap: !widget.enabled
                          ? null
                          : () {
                              _selected.add(id);
                              _changed();
                            },
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
