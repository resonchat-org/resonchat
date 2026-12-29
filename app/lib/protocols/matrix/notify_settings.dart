// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/notify_mode.dart';

/// Sender rules alone would apply to every room and lose to a room mute.
/// Keep our room-scoped exceptions ahead of the SDK's mute override.
class MatrixNotifySettings {
  MatrixNotifySettings(this.room);
  final mx.Room room;
  static const _kind = mx.PushRuleKind.override;
  static const _types = [
    mx.EventTypes.Message,
    mx.EventTypes.Encrypted,
    mx.EventTypes.Sticker,
  ];

  String _id(String sender, String type) =>
      'resonchat.notify.${base64Url.encode(utf8.encode(jsonEncode([room.id, sender, type])))}';

  Map<String, _ExceptionRule> _rules() {
    final rules = <String, _ExceptionRule>{};
    var afterMute = false;
    for (final rule
        in room.client.globalPushRules?.override ?? const <mx.PushRule>[]) {
      if (rule.ruleId == room.id) afterMute = true;
      if (!rule.ruleId.startsWith('resonchat.notify.')) continue;
      final conditions = rule.conditions;
      if (conditions == null) continue;
      final sender = conditions
          .where((c) => c.key == 'sender')
          .firstOrNull
          ?.value;
      final type = conditions.where((c) => c.key == 'type').firstOrNull?.value;
      if (sender is String &&
          type is String &&
          _types.contains(type) &&
          rule.ruleId == _id(sender, type)) {
        rules[rule.ruleId] = (
          sender: sender,
          enabled: rule.enabled,
          afterMute: afterMute,
        );
      }
    }
    return rules;
  }

  Set<String> get except => _rules().values.map((rule) => rule.sender).toSet();

  Future<void> save(ChatNotifyMode mode, {Set<String>? except}) async {
    final client = room.client;
    final previous = room.pushRuleState;
    final next = switch (mode) {
      ChatNotifyMode.never => mx.PushRuleState.dontNotify,
      ChatNotifyMode.highlights => mx.PushRuleState.mentionsOnly,
      ChatNotifyMode.all => mx.PushRuleState.notify,
    };
    final existing = _rules();
    final selected =
        except ?? existing.values.map((rule) => rule.sender).toSet();
    await room.setPushRuleState(next);
    for (final entry in existing.entries) {
      if (!selected.contains(entry.value.sender)) {
        await client.deletePushRule(_kind, entry.key);
      }
    }
    for (final sender in selected) {
      for (final type in _types) {
        final id = _id(sender, type);
        final old = existing[id];
        final enabled = next != mx.PushRuleState.notify;
        final moveBeforeMute =
            next == mx.PushRuleState.dontNotify &&
            (previous != next || old?.afterMute == true);
        if (old == null || moveBeforeMute) {
          await client.setPushRule(
            _kind,
            id,
            [
              'notify',
              {'set_tweak': 'sound', 'value': 'default'},
            ],
            before: next == mx.PushRuleState.dontNotify ? room.id : null,
            conditions: [
              for (final (key, value) in [
                ('room_id', room.id),
                ('sender', sender),
                ('type', type),
              ])
                mx.PushCondition(
                  kind: 'event_property_is',
                  key: key,
                  value: value,
                ),
            ],
          );
        }
        if ((old?.enabled ?? true) != enabled) {
          await client.setPushRuleEnabled(_kind, id, enabled);
        }
      }
    }
  }
}

typedef _ExceptionRule = ({String sender, bool enabled, bool afterMute});
