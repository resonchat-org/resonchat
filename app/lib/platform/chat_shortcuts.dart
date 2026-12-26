// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/security/app_lock.dart';

typedef _Entry = ({String key, String label});

/// The inbox already orders pinned and recent chats across enabled accounts.
class ChatShortcuts {
  ChatShortcuts(this.open) {
    _channel.setMethodCallHandler((_) => _take());
    AppLock.instance.addListener(_refresh);
    unawaited(_take());
  }

  static const _channel = MethodChannel('org.resonchat.resonchat/shortcuts');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final ValueChanged<String> open;
  List<AccountChat>? _inbox;
  List<_Entry>? _published;
  bool _disposed = false;
  String? _pending;

  void update(List<AccountChat> inbox) {
    _inbox = inbox;
    _refresh();
    _openPending();
  }

  // A cold launch may arrive before the first inbox snapshot. Never trust an
  // Android intent to supply a valid or still active conversation.
  Future<void> _take() async {
    try {
      final key = await _channel.invokeMethod<String>('take');
      if (_disposed || key == null || AppLock.instance.enabled) return;
      _pending = key;
      _openPending();
    } on MissingPluginException {
      // Android 7.0 predates dynamic shortcuts.
    } on PlatformException {
      // A launcher failure must not interrupt normal app startup.
    }
  }

  void _openPending() {
    final inbox = _inbox;
    final key = _pending;
    if (inbox == null || key == null) return;
    _pending = null;
    if (!AppLock.instance.enabled && inbox.any((row) => row.ref.key == key)) {
      open(key);
    }
  }

  void _refresh() {
    final inbox = _inbox;
    final hidden = AppLock.instance.enabled;
    if (hidden) {
      _pending = null;
    } else if (inbox == null) {
      return;
    }
    final entries = <_Entry>[
      if (!hidden)
        for (final row in inbox!.take(4))
          (
            key: row.ref.key,
            label: row.chat.conversationName.trim().isEmpty
                ? row.chat.id
                : row.chat.conversationName,
          ),
    ];
    if (listEquals(_published, entries)) return;
    _published = entries;
    unawaited(
      _replace(entries).then((ok) {
        if (!ok && identical(_published, entries)) _published = null;
      }),
    );
  }

  static Future<bool> _replace(List<_Entry> entries) async {
    try {
      return await _channel.invokeMethod<bool>('replace', [
            for (final entry in entries) [entry.key, entry.label],
          ]) ??
          false;
    } on MissingPluginException {
      // There is no launcher integration on API 24.
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// The startup disguise can prevent the main widget from mounting.
  static Future<void> clearIfLocked() async {
    if (supported && AppLock.instance.enabled) await _replace(const []);
  }

  void dispose() {
    _disposed = true;
    AppLock.instance.removeListener(_refresh);
    _channel.setMethodCallHandler(null);
  }
}
