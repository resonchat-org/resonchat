// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/conversation/preview_text.dart';

const String kNoPreviewText = 'New message';
const int kMaxPreviewLength = 80;

enum NotifyReason {
  blocked,
  carbon,
  readingThisConversation,
  archived,
  muted,
  notHighlighted,
  appInForeground,
  undecryptable,
  highlighted,
  incoming,
}

/// A null notification body suppresses the alert. Unread badges are independent.
class NotifyDecision {
  const NotifyDecision.silent(this.reason, {this.countsAsUnread = false})
    : notificationBody = null;

  const NotifyDecision.alert(this.reason, String body)
    : notificationBody = body,
      countsAsUnread = true;
  final NotifyReason reason;
  final bool countsAsUnread;
  final String? notificationBody;
}

class NotifyIdentity {
  const NotifyIdentity({required this.jid, this.nickname});
  final String jid;
  final String? nickname;

  String get label {
    final nick = nickname?.trim() ?? '';
    return nick.isNotEmpty ? nick : localpart;
  }

  String get localpart {
    final at = jid.indexOf('@');
    final bare = at > 0 ? jid.substring(0, at) : jid;
    final slash = bare.indexOf('/');
    return slash > 0 ? bare.substring(0, slash) : bare;
  }

  @override
  String toString() => 'NotifyIdentity($jid, $nickname)';
}

class NotifyPolicy {
  const NotifyPolicy({
    required this.sender,
    required this.me,
    this.body = '',
    this.muted = false,
    this.alwaysNotify = true,
    this.exceptSender = false,
    this.archived = false,
    this.isGroup = false,
    this.carbon = false,
    this.undecryptable = false,
    this.blocked = false,
    this.appInForeground = false,
    this.reading = false,
    this.privateMessage = false,
  });
  final NotifyIdentity sender;
  final NotifyIdentity me;
  final String body;
  final bool muted;
  final bool alwaysNotify;

  /// This sender can notify even when the group is muted.
  final bool exceptSender;
  final bool archived;
  final bool isGroup;
  final bool carbon;
  final bool undecryptable;
  final bool blocked;
  final bool appInForeground;
  final bool reading;
  final bool privateMessage;
}

/// Match a whole nickname with an optional leading @.
RegExp nickHighlightPattern(String nick) {
  final escaped = RegExp.escape(nick);
  return RegExp(
    '(?<=(^|\\s))@?$escaped(?=\\s|\$|\\p{P})',
    caseSensitive: false,
    unicode: true,
  );
}

Set<String> highlightNamesFor({String? nickname, String? meJid}) {
  final names = <String>{
    if (nickname != null) nickname.trim(),
    if (meJid != null && meJid.isNotEmpty) NotifyIdentity(jid: meJid).localpart,
  }..removeWhere((n) => n.isEmpty);
  return names;
}

bool bodyHighlightsNick(String body, Iterable<String> names) {
  if (body.isEmpty) return false;
  for (final name in names) {
    if (name.isEmpty) continue;
    if (nickHighlightPattern(name).hasMatch(body)) return true;
  }
  return false;
}

bool mentionsUser(NotifyPolicy policy) {
  if (policy.undecryptable) return false;
  if (!policy.isGroup) return false;
  if (policy.privateMessage) return true;
  return bodyHighlightsNick(
    policy.body,
    highlightNamesFor(nickname: policy.me.nickname, meJid: policy.me.jid),
  );
}

/// Apply suppression rules in priority order. Muting preserves unread counts.
NotifyDecision decide(NotifyPolicy policy) {
  if (policy.blocked) return const NotifyDecision.silent(NotifyReason.blocked);
  if (policy.carbon) return const NotifyDecision.silent(NotifyReason.carbon);
  if (policy.reading) {
    return const NotifyDecision.silent(NotifyReason.readingThisConversation);
  }
  if (policy.archived) {
    return const NotifyDecision.silent(NotifyReason.archived);
  }
  if (policy.muted && !policy.exceptSender) {
    return const NotifyDecision.silent(
      NotifyReason.muted,
      countsAsUnread: true,
    );
  }
  final highlighted = !policy.alwaysNotify && mentionsUser(policy);
  if (!policy.alwaysNotify && !highlighted && !policy.exceptSender) {
    return const NotifyDecision.silent(
      NotifyReason.notHighlighted,
      countsAsUnread: true,
    );
  }
  if (policy.appInForeground) {
    return const NotifyDecision.silent(
      NotifyReason.appInForeground,
      countsAsUnread: true,
    );
  }
  if (policy.undecryptable) {
    return const NotifyDecision.alert(
      NotifyReason.undecryptable,
      kNoPreviewText,
    );
  }
  return NotifyDecision.alert(
    highlighted ? NotifyReason.highlighted : NotifyReason.incoming,
    previewText(policy),
  );
}

String previewText(NotifyPolicy policy) {
  if (policy.blocked || policy.undecryptable || policy.carbon) {
    return kNoPreviewText;
  }
  final body = _oneLine(policy.body);
  if (body.isEmpty) return kNoPreviewText;
  final who = policy.isGroup ? _oneLine(policy.sender.label) : '';
  return truncatePreview(who.isEmpty ? body : '$who: $body', kMaxPreviewLength);
}

String _oneLine(String raw) => raw.replaceAll(RegExp(r'\s+'), ' ').trim();
