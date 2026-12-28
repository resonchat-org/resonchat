// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/persistence/local_cache.dart';
import 'package:resonchat/protocols/matrix/permissions.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';

class RoomPermissions extends StatelessWidget {
  const RoomPermissions(this.room, this.run, {super.key, required this.busy});
  final mx.Room room;
  final Future<void> Function(Future<void> Function()) run;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = {
      'invite': l.inviteMember,
      'kick': l.removeMember,
      'ban': l.banFromRoom,
      'redact': l.retractMessage,
      if (!room.isSpace)
        (room.encrypted ? mx.EventTypes.Encrypted : mx.EventTypes.Message):
            l.sendMessage,
      mx.EventTypes.RoomName: l.editRoomName,
      mx.EventTypes.RoomTopic: l.editSubject,
      mx.EventTypes.RoomAvatar: l.changeAvatar,
      mx.EventTypes.RoomJoinRules: l.roomSettingsAccess,
      if (room.isSpace) mx.EventTypes.SpaceChild: l.manageChildren,
      mx.EventTypes.RoomPowerLevels: l.roomSettingsPermissions,
    };
    final content = room.getState(mx.EventTypes.RoomPowerLevels)?.content;
    if (content == null) return const SizedBox.shrink();
    final own = room.ownPowerLevel.level;
    return ExpansionTile(
      key: PageStorageKey(('permissions', room.id)),
      title: Text(l.roomSettingsPermissions),
      children: [
        ListTile(subtitle: Text(l.matrixLevelHint)),
        for (final entry in labels.entries)
          Builder(
            builder: (ctx) {
              final current = requiredPower(content, entry.key);
              return ListTile(
                title: Text(entry.value),
                trailing: Text('$current'),
                onTap: busy || !room.canChangePowerLevel || current > own
                    ? null
                    : () => run(() async {
                        final text = await showTextInputDialog(
                          context,
                          entry.value,
                          description: l.matrixLevelHint,
                          hint: '0 – $own',
                          submit: l.save,
                        );
                        if (text == null || text == '$current') return;
                        await setRequiredPower(
                          room,
                          entry.key,
                          current,
                          int.parse(text),
                        );
                      }),
              );
            },
          ),
      ],
    );
  }
}

class DirectoryVisibility extends StatefulWidget {
  const DirectoryVisibility(this.room, {super.key});
  final mx.Room room;
  @override
  State<DirectoryVisibility> createState() => _DirectoryVisibilityState();
}

class _DirectoryVisibilityState extends State<DirectoryVisibility> {
  mx.Room get room => widget.room;
  static final _cache = Expando<SessionCache<String, mx.Visibility?>>();
  SessionCache<String, mx.Visibility?> get cache =>
      _cache[room.client] ??= SessionCache();
  late Future<mx.Visibility?> visibility = cache.read(
    room.id,
    () => room.client.getRoomVisibilityOnDirectory(room.id),
  );
  bool saving = false;
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: visibility,
    builder: (context, snapshot) {
      final l = context.l10n;
      if (!snapshot.hasData) return const SizedBox.shrink();
      return SwitchListTile(
        title: Text(l.roomSettingsPublic),
        subtitle: Text(l.roomSettingsPublicSummary),
        value: snapshot.data == mx.Visibility.public,
        onChanged: saving
            ? null
            : (value) async {
                final next = value
                    ? mx.Visibility.public
                    : mx.Visibility.private;
                setState(() => saving = true);
                try {
                  await room.client.setRoomVisibilityOnDirectory(
                    room.id,
                    visibility: next,
                  );
                  cache.invalidate(room.id);
                  visibility = cache.read(room.id, () async => next);
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          describeRoomError(l, error, l.matrixActionFailed),
                        ),
                      ),
                    );
                  }
                } finally {
                  if (mounted) setState(() => saving = false);
                }
              },
      );
    },
  );
}
