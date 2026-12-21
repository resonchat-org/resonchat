// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/encryption/megolm.dart';
import 'package:resonchat/protocols/matrix/session.dart';

const _legacy = 'org.matrix.msc3381.poll';
const _stable = 'm.poll';
const _text = 'org.matrix.msc1767.text';
const _reference = 'm.reference';

String _label(Object? value) {
  if (value is! Map) return '';
  final text = value['m.text'] ?? value[_text] ?? value['body'];
  if (text is String) return text.trim();
  if (text is List) {
    for (final item in text) {
      if (item is Map && item['body'] is String) {
        return (item['body'] as String).trim();
      }
    }
  }
  return '';
}

bool isPollUpdate(String type) =>
    type == '$_legacy.response' ||
    type == '$_legacy.end' ||
    type == '$_stable.response' ||
    type == '$_stable.end';

class MatrixPoll {
  MatrixPoll._(
    this.event,
    this.prefix,
    this.question,
    this.options,
    this.limit,
    this.hidden,
  );
  final mx.Event event;
  final String prefix, question;
  final Map<String, String> options;
  final int limit;
  final bool hidden;
  bool get canEnd =>
      event.senderId == event.room.client.userID || event.room.canRedact;

  static bool starts(String type) =>
      type == '$_legacy.start' || type == '$_stable.start';
  static MatrixPoll? parse(mx.Event event) {
    if (event.redacted || !starts(event.type)) return null;
    final prefix = event.type.startsWith('m.') ? _stable : _legacy;
    final content = event.content[event.type] ?? event.content['m.poll'];
    if (content is! Map) return null;
    final question = _label(content['question']);
    final answers = content['answers'];
    if (question.isEmpty ||
        answers is! List ||
        answers.length < 2 ||
        answers.length > 20) {
      return null;
    }
    final options = <String, String>{};
    for (final answer in answers) {
      if (answer is! Map) return null;
      final id = answer['id'];
      final label = _label(answer);
      if (id is! String ||
          id.isEmpty ||
          label.isEmpty ||
          options.containsKey(id)) {
        return null;
      }
      options[id] = label;
    }
    final max = content['max_selections'];
    return MatrixPoll._(
      event,
      prefix,
      question,
      options,
      max is int ? max.clamp(1, options.length) : 1,
      content['kind'] != '$prefix.disclosed',
    );
  }

  /// Only the latest ballot per sender counts. An invalid replacement spoils
  /// the old ballot. A poll closes at the first authorized end event.
  PollResult tally(Iterable<mx.Event> events) {
    final room = event.room;
    final ordered =
        events
            .where(
              (e) =>
                  !e.redacted &&
                  e.room.id == room.id &&
                  e.relationshipType == _reference &&
                  e.relationshipEventId == event.eventId &&
                  !e.originServerTs.isBefore(event.originServerTs),
            )
            .toList()
          ..sort((a, b) {
            final t = a.originServerTs.compareTo(b.originServerTs);
            return t != 0 ? t : a.eventId.compareTo(b.eventId);
          });
    final votes = <String, Set<String>>{};
    bool closed = false;
    for (final e in ordered) {
      if (e.type == '$prefix.end') {
        if (e.senderId != event.senderId) {
          final power = room
              .getState(mx.EventTypes.RoomPowerLevels)
              ?.content['redact'];
          if (room.getPowerLevelByUserId(e.senderId) <
              mx.PowerLevel(power is int ? power : 50)) {
            continue;
          }
        }
        closed = true;
        break;
      }
      if (e.type != '$prefix.response') continue;
      final response = e.content[e.type];
      final answers = response is Map
          ? response['answers']
          : e.content['m.selections'];
      votes.remove(e.senderId);
      if (answers is! List ||
          answers.length > limit ||
          answers.isEmpty ||
          !answers.every(options.containsKey)) {
        continue;
      }
      votes[e.senderId] = answers.cast<String>().toSet();
    }
    return (
      closed: closed,
      mine: votes[room.client.userID] ?? <String>{},
      counts: {
        if (!hidden || closed)
          for (final id in options.keys)
            id: votes.values.where((v) => v.contains(id)).length,
      },
    );
  }

  static Future<void> _send(
    mx.Room room,
    String type,
    Map<String, dynamic> content,
  ) async {
    requireEncryptionIfNeeded(room);
    if (room.membership != mx.Membership.join ||
        !room.canSendEvent(room.encrypted ? mx.EventTypes.Encrypted : type)) {
      throw StateError('Cannot send this event');
    }
    if (await room.sendEvent(content, type: type, displayPendingEvent: false) ==
        null) {
      throw StateError('Poll event failed');
    }
  }

  static Future<void> create(
    mx.Room room,
    String question,
    List<String> labels,
    bool hidden,
  ) async {
    final options = labels.map((label) => label.trim()).toList();
    if (question.trim().isEmpty ||
        options.length < 2 ||
        options.length > 20 ||
        options.any((s) => s.isEmpty) ||
        options.toSet().length != options.length) {
      throw ArgumentError('Invalid poll');
    }
    const type = '$_legacy.start';
    await _send(room, type, {
      _text: [
        question,
        for (int i = 0; i < options.length; i++) '${i + 1}. ${options[i]}',
      ].join('\n'),
      type: {
        'question': {_text: question},
        'kind': hidden ? '$_legacy.undisclosed' : '$_legacy.disclosed',
        'max_selections': 1,
        'answers': [
          for (int i = 0; i < options.length; i++)
            {'id': 'a$i', _text: options[i]},
        ],
      },
    });
  }

  Map<String, String> get _relation => {
    'rel_type': _reference,
    'event_id': event.eventId,
  };
  Future<void> vote(Set<String> ids) {
    if (ids.isEmpty || ids.length > limit || !ids.every(options.containsKey)) {
      throw ArgumentError('Invalid ballot');
    }
    final type = '$prefix.response';
    return _send(event.room, type, {
      'm.relates_to': _relation,
      if (prefix == _legacy)
        type: {'answers': ids.toList()}
      else
        'm.selections': ids.toList(),
    });
  }

  Future<void> end(String description) {
    if (!canEnd) throw StateError('Not a poll moderator');
    final type = '$prefix.end';
    return _send(event.room, type, {
      'm.relates_to': _relation,
      type: <String, dynamic>{},
      if (prefix == _legacy)
        _text: description
      else
        'm.text': [
          {'body': description},
        ],
    });
  }
}

typedef PollResult = ({bool closed, Set<String> mine, Map<String, int> counts});

class RoomPolls {
  RoomPolls(this.session, this.id);
  final MatrixSession session;
  final String id;
  mx.Room get room => session.rooms.room(id);
  final _local = <String, Map<String, mx.Event>>{};
  bool affectsPolls(mx.Event e) =>
      e.room.id == id &&
      (e.type.startsWith('$_legacy.') ||
          e.type.startsWith('$_stable.') ||
          e.type == 'm.room.redaction');
  Future<List<MatrixPoll>> list() async {
    final events = await session.client.database.getEventList(room);
    _local.clear();
    for (final e in events) {
      final target = e.relationshipEventId;
      if (target != null && e.relationshipType == _reference) {
        (_local[target] ??= {})[e.eventId] = e;
      }
    }
    return [
      for (final event in events)
        if (!session.blocks.contains(event.senderId)) ?MatrixPoll.parse(event),
    ];
  }

  Future<PollResult> results(MatrixPoll poll) async {
    final relations = <String, mx.Event>{...?_local[poll.event.eventId]};
    final timeline = await room.getTimeline(limit: 1);
    try {
      await timeline.fetchAggregatedEvents(poll.event.eventId, _reference);
      for (final e in poll.event.aggregatedEvents(timeline, _reference)) {
        relations[e.eventId] ??= e;
      }
      return poll.tally(
        // Ignoring a moderator hides their votes but cannot reopen a poll.
        relations.values.where(
          (e) =>
              e.type == '${poll.prefix}.end' ||
              !session.blocks.contains(e.senderId),
        ),
      );
    } finally {
      timeline.cancelSubscriptions();
    }
  }
}
