// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/protocols/matrix/notify_settings.dart';

class _Client extends Fake implements mx.Client {
  @override
  mx.UserId get userID => const mx.UserId('@me:test');
  @override
  final mx.PushRuleSet globalPushRules = mx.PushRuleSet(override: [], room: []);

  List<mx.PushRule> _rules(mx.PushRuleKind kind) =>
      kind == mx.PushRuleKind.override
      ? globalPushRules.override!
      : globalPushRules.room!;

  @override
  Future<void> deletePushRule(mx.PushRuleKind kind, String ruleId) async =>
      _rules(kind).removeWhere((rule) => rule.ruleId == ruleId);

  @override
  Future<void> setPushRuleEnabled(
    mx.PushRuleKind kind,
    String ruleId,
    bool enabled,
  ) async {
    _rules(kind).singleWhere((rule) => rule.ruleId == ruleId).enabled = enabled;
  }

  @override
  Future<void> setPushRule(
    mx.PushRuleKind kind,
    String ruleId,
    List<Object?> actions, {
    String? before,
    String? after,
    List<mx.PushCondition>? conditions,
    String? pattern,
  }) async {
    final rules = _rules(kind);
    final old = rules.where((rule) => rule.ruleId == ruleId).firstOrNull;
    rules.remove(old);
    rules.insert(
      before == null ? 0 : rules.indexWhere((r) => r.ruleId == before),
      mx.PushRule(
        actions: actions,
        conditions: conditions,
        ruleId: ruleId,
        default$: false,
        enabled: old?.enabled ?? true,
      ),
    );
  }
}

class _Room extends mx.Room {
  _Room(String id, mx.Client client) : super(id: mx.RoomId(id), client: client);
  @override
  mx.User unsafeGetUserFromMemoryOrFallback(mx.UserId mxID) =>
      mx.User(mxID, room: this, displayName: 'Me');
}

void main() {
  test('Matrix exceptions follow mute changes and only notify for the selected room and sender', () async {
    final client = _Client();
    final room = _Room('!room:test', client);
    final other = _Room('!other:test', client);
    final settings = MatrixNotifySettings(room);
    const alice = '@alice:test';
    bool notifies(
      mx.Room target,
      String sender, [
      String type = mx.EventTypes.Message,
    ]) => mx.PushruleEvaluator.fromRuleset(client.globalPushRules)
        .match(
          mx.Event(
            room: target,
            senderId: mx.UserId(sender),
            type: type,
            content: {'body': 'hello'},
            eventId: const mx.EventId(r'$message'),
            originServerTs: DateTime.utc(2026),
          ),
        )
        .notify;
    await MatrixNotifySettings(other).save(ChatNotifyMode.never);
    await settings.save(ChatNotifyMode.highlights, except: {alice});
    expect(notifies(room, alice), isTrue);
    expect(notifies(room, '@bob:test'), isFalse);
    expect(notifies(other, alice), isFalse);
    expect(MatrixNotifySettings(other).except, isEmpty);
    await settings.save(ChatNotifyMode.never);
    expect(notifies(room, alice, mx.EventTypes.Encrypted), isTrue);
    expect(notifies(room, alice, mx.EventTypes.RoomMember), isFalse);
    expect(notifies(room, '@bob:test'), isFalse);
    await settings.save(ChatNotifyMode.all);
    expect(settings.except, {alice});
    await settings.save(ChatNotifyMode.never);
    expect(notifies(room, alice), isTrue);
    await settings.save(ChatNotifyMode.never, except: {});
    expect(notifies(room, alice), isFalse);
    expect(settings.except, isEmpty);
  });
}
