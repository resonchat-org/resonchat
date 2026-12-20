// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:logging/logging.dart';

/// Weighted length of a reply. A Han character counts as two.
const autoReplyMaxChars = 500;

/// A later message is answered only when it arrives strictly after this gap.
const autoReplyMinGap = Duration(seconds: 1);

final _hanChar = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]');

/// Every character counts as one, and each Han character counts as two.
int autoReplyChars(String text) {
  var count = 0;
  for (final rune in text.runes) {
    final ch = String.fromCharCodes([rune]);
    count += _hanChar.hasMatch(ch) ? 2 : 1;
  }
  return count;
}

bool autoReplyWithinLimit(String reply) =>
    autoReplyChars(reply) <= autoReplyMaxChars;

/// Arrival times of live messages, per chat. A burst closer than
/// [autoReplyMinGap] keeps only the first message.
class AutoReplyBurst {
  final Map<String, DateTime> _last = {};

  /// Records [at] and reports whether it is too close to the previous
  /// arrival in [conversationId]. Equal to [autoReplyMinGap] still counts as too soon.
  bool tooSoon(String conversationId, DateTime at) {
    final previous = _last[conversationId];
    _last[conversationId] = at;
    if (previous == null) return false;
    final gap = at.difference(previous);
    if (gap.isNegative) return false;
    return gap <= autoReplyMinGap;
  }
}

/// One rule. List order is match order: the first hit replies.
class AutoReplyRule {
  const AutoReplyRule({
    required this.id,
    required this.pattern,
    required this.reply,
  });

  final String id;
  final String pattern;
  final String reply;

  Map<String, String> toJson() => {
    'id': id,
    'pattern': pattern,
    'reply': reply,
  };

  static AutoReplyRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final pattern = raw['pattern'];
    final reply = raw['reply'];
    if (id is! String || pattern is! String || reply is! String) return null;
    if (id.isEmpty) return null;
    return AutoReplyRule(id: id, pattern: pattern, reply: reply);
  }
}

class AutoReplyConfig {
  const AutoReplyConfig({required this.enabled, required this.rules});

  final bool enabled;
  final List<AutoReplyRule> rules;

  static const empty = AutoReplyConfig(enabled: false, rules: []);

  Map<String, Object> toJson() => {
    'enabled': enabled,
    'rules': [for (final rule in rules) rule.toJson()],
  };
}

/// False for a blank pattern or one Dart cannot compile.
bool isAutoReplyPatternValid(String pattern) {
  if (pattern.isEmpty) return false;
  try {
    RegExp(pattern);
    return true;
  } on FormatException {
    return false;
  }
}

/// First rule whose pattern matches [body], or null.
///
/// Disabled configs, blank replies, and patterns that do not compile are
/// skipped. An empty pattern is not treated as "match everything".
AutoReplyRule? matchAutoReply(AutoReplyConfig config, String body) {
  if (!config.enabled || body.isEmpty) return null;
  for (final rule in config.rules) {
    final reply = rule.reply.trim();
    if (reply.isEmpty ||
        !autoReplyWithinLimit(reply) ||
        !isAutoReplyPatternValid(rule.pattern)) {
      continue;
    }
    if (RegExp(rule.pattern).hasMatch(body)) return rule;
  }
  return null;
}

/// One instance per account session. Adapters supply live direct messages and
/// send through their own transport so encryption and delivery state are preserved.
class AutoReplyEngine {
  AutoReplyEngine(this._load);

  final Future<AutoReplyConfig> Function() _load;
  final _burst = AutoReplyBurst();
  final _seen = <(String, String)>{};
  static final _log = Logger('AutoReply');

  Future<void> handle({
    required String conversationId,
    required String? eventId,
    required String body,
    required Future<void> Function(String reply) send,
  }) async {
    final text = body.trim();
    if (text.isEmpty) return;
    if (eventId != null && eventId.isNotEmpty) {
      if (!_seen.add((conversationId, eventId))) return;
      if (_seen.length > 200) _seen.remove(_seen.first);
    }
    if (_burst.tooSoon(conversationId, DateTime.now())) return;

    try {
      final rule = matchAutoReply(await _load(), text);
      if (rule == null) return;
      final reply = rule.reply.trim();
      if (reply != text) await send(reply);
    } catch (error, stack) {
      _log.warning('Auto-reply failed', error, stack);
    }
  }
}
