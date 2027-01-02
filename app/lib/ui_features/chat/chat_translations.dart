// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/legacy.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_features/chat/message/reply_quote.dart';

/// Local translations belong to an open chat, not to a protocol or sender.
final chatTranslationsProvider = ChangeNotifierProvider.autoDispose
    .family<ChatTranslations, String>((ref, key) {
      final chat = localChat(key);
      final dao = chat.db.translationsDao;
      return ChatTranslations(
        settings: globalDatabase.preferencesDao.watchTranslation(),
        choice: dao.chatTranslationChoice(chat.id),
        save: (value) => dao.setChatTranslationChoice(chat.id, value),
        service: translationService,
      );
    });

/// An edit must never inherit a caption (or an outstanding request).
typedef _Version = (String, String, String, DateTime?);
_Version _version(ChatMessage m) => (m.id, m.body, m.forwardBody, m.editedAt);

bool _isIncomingText(ChatMessage message) =>
    message.incoming &&
    !message.isPoll &&
    !message.retracted &&
    !message.security.decryptionFailed &&
    message.mediaUrl.isEmpty &&
    message.localPath.isEmpty &&
    message.mediaName.isEmpty;

/// Exclude quoted content, coordinates and messages without words.
final _letters = RegExp(r'\p{L}', unicode: true);

class ChatTranslations extends ChangeNotifier {
  ChatTranslations({
    required Stream<TranslationPrefs> settings,
    required Future<ChatTranslationChoice> choice,
    required this._save,
    required this._service,
  }) {
    _settings = settings.listen(
      _configure,
      onError: (Object _) => _configure(null),
    );
    unawaited(_restore(choice));
  }

  final Future<void> Function(ChatTranslationChoice) _save;
  final TranslationService _service;
  late final StreamSubscription<TranslationPrefs> _settings;
  TranslationPrefs? _configured;
  ChatTranslationChoice? _choice;
  bool _disposed = false;
  bool _saving = false;
  String _language = '';
  int _running = 0;

  final _visible = <_Version, String>{};
  final _queue = <_Version, String>{};
  final _loading = <_Version, Object>{};
  final _manual = <_Version>{};
  final _failed = <_Version>{};
  final _results = <_Version, String>{};

  ({bool automatic, Object error})? failure;
  TranslationPrefs? get configured => _configured;

  bool get enabled =>
      _configured != null && _choice?.enabledRevision == _configured!.revision;

  bool get busy => _saving || _choice == null;

  Future<void> _restore(Future<ChatTranslationChoice> choice) async {
    try {
      _choice = await choice;
    } catch (_) {
      _choice = const ChatTranslationChoice.disabled();
    }
    if (_disposed) return;
    notifyListeners();
  }

  void _configure(TranslationPrefs? value) {
    if (_disposed) return;
    // Validate a configuration once, not on every listening bubble update.
    _reset();
    _configured = value != null && _service.isConfigured(value) ? value : null;
    notifyListeners();
  }

  void _reset() {
    _visible.clear();
    _queue.clear();
    _manual.clear();
    _loading.clear();
    _failed.clear();
    _results.clear();
    failure = null;
  }

  /// Revoke locally before awaiting storage. Grant only after a successful
  /// write, and only to the exact service the user just reviewed.
  Future<void> choose(ChatTranslationChoice value) async {
    if (_disposed || _saving) return;
    final revision = value.enabledRevision;
    if (revision != null && configured?.revision != revision) return;
    _saving = true;
    _visible.clear();
    if (revision == null) {
      _choice = value;
      _loading.removeWhere((key, _) => !_manual.contains(key));
      failure = null;
      _failed.clear();
    }
    notifyListeners();
    try {
      await _save(value);
      _choice = value;
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// No work waits offscreen. Selected manual requests are independent of
  /// scrolling; any automatic requests already sent still occupy a slot.
  void pause() => _visible.clear();

  void _setLanguage(String language) {
    if (language == _language) return;
    _language = language;
    _reset();
    notifyListeners();
  }

  void observe(
    Iterable<ChatMessage> messages, {
    required String language,
    required bool Function(String eventId) hasTranslation,
  }) {
    if (!enabled || busy) return;
    _setLanguage(language);
    _visible.clear();
    for (final m in messages) {
      if (!_isIncomingText(m) || hasTranslation(m.eventId)) continue;
      final key = _version(m);
      if (_manual.contains(key) || _results.containsKey(key)) continue;
      final body = (splitLeadingQuote(m.body)?.body ?? m.body).trim();
      if (!_letters.hasMatch(body) || GeoPoint.tryParse(body) != null) continue;
      _visible[key] = body;
    }
    _pump();
  }

  /// Selecting Translate on a pending/finished automatic translation turns
  /// it into a manual one without sending the text a second time.
  void translate(ChatMessage message, String body, String language) {
    if (configured == null) return;
    _setLanguage(language);
    final key = _version(message);
    _manual.add(key);
    _failed.remove(key);
    if (!_loading.containsKey(key) && !_results.containsKey(key)) {
      _queue[key] = body;
    }
    _pump();
    notifyListeners();
  }

  ({String? text, TranslationEngineId? engine, bool loading, bool manual}) row(
    ChatMessage message,
    String language,
  ) {
    final key = _version(message);
    final manual = _manual.contains(key);
    final show =
        language == _language &&
        !message.retracted &&
        !message.security.decryptionFailed &&
        (manual || enabled);
    final text = show ? _results[key] : null;
    return (
      text: text,
      engine: text == null ? null : _configured?.engine,
      loading: show && (_loading.containsKey(key) || _queue.containsKey(key)),
      manual: manual,
    );
  }

  void retry() {
    if (_disposed || !enabled) return;
    _failed.clear();
    failure = null;
    _pump();
  }

  void _pump() {
    final prefs = configured;
    if (_disposed || prefs == null) return;
    while (_running < 2) {
      final next =
          _queue.entries.firstOrNull ??
          _visible.entries
              .where(
                (e) =>
                    !_loading.containsKey(e.key) &&
                    !_failed.contains(e.key) &&
                    !_results.containsKey(e.key) &&
                    !_manual.contains(e.key),
              )
              .firstOrNull;
      if (next == null) return;
      _queue.remove(next.key);
      final request = _loading[next.key] = Object();
      _running++;
      unawaited(_run(next.key, next.value, prefs, request));
      notifyListeners();
    }
  }

  Future<void> _run(
    _Version key,
    String body,
    TranslationPrefs prefs,
    Object request,
  ) async {
    bool current() => identical(_loading[key], request);
    try {
      final result = await _service.translateOnce(
        body,
        prefs: prefs,
        uiLanguageCode: _language,
      );
      if (current()) _results[key] = result.text;
    } catch (error) {
      if (!current()) return;
      final manual = _manual.remove(key);
      if (manual || failure?.automatic != true) {
        failure = (automatic: !manual, error: error);
      }
      _failed.add(key);
    } finally {
      _running--;
      if (current()) {
        _loading.remove(key);
        notifyListeners();
      }
      _pump();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_settings.cancel());
    _reset();
    super.dispose();
  }
}
