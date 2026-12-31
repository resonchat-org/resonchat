// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// External message translation (LibreTranslate / DeepL / Offline Translator).
// Prefs in [globalDatabase]. Offline Translator is the Android app's binder API.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/offline_translator_engine.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';

String translationEngineLabel(AppLocalizations l10n, TranslationEngineId id) {
  return switch (id) {
    TranslationEngineId.libreTranslate => l10n.translationLibreTranslate,
    TranslationEngineId.deepL => l10n.translationDeepL,
    TranslationEngineId.offlineTranslator => l10n.translationOfflineTranslator,
  };
}

/// Translation form with engine, base URL, API key, DeepL Pro host, test connection.
Future<void> showTranslationSettingsSheet(BuildContext context) {
  return showAdaptivePanel<void>(
    context: context,
    size: FormSize.large,
    scrollable: false,
    title: context.l10n.translation,
    builder: (_) => const _TranslationSettingsSheet(),
  );
}

class _TranslationSettingsSheet extends StatefulWidget {
  const _TranslationSettingsSheet();

  @override
  State<_TranslationSettingsSheet> createState() =>
      _TranslationSettingsSheetState();
}

class _TranslationSettingsSheetState extends State<_TranslationSettingsSheet> {
  bool _ready = false;
  bool _testing = false;
  VoidCallback? _dismissTestError;
  TranslationEngineId _engine = TranslationEngineId.libreTranslate;
  bool _deepLPro = false;
  bool _missingConfig = false;
  final _baseUrl = TextEditingController();
  final _apiKey = TextEditingController();

  // Unsaved keys stay with their service, even when switching back and forth.
  final _keys = <(TranslationEngineId, String), String>{};
  (TranslationEngineId, String) get _service => (
    _engine,
    _engine == TranslationEngineId.libreTranslate ? _baseUrl.text.trim() : '',
  );

  void _restoreKey() {
    _apiKey.text = _keys[_service] ?? '';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await globalDatabase.preferencesDao.loadTranslation();
    if (!mounted) return;
    setState(() {
      _engine = prefs.engine;
      _deepLPro = prefs.deepLPro;
      _baseUrl.text = prefs.baseUrl;
      if (_engine != TranslationEngineId.offlineTranslator) {
        _keys[_service] = prefs.apiKey;
        _restoreKey();
      }
      _ready = true;
    });
  }

  TranslationPrefs _current() => TranslationPrefs(
    engine: _engine,
    baseUrl: _baseUrl.text,
    apiKey: _apiKey.text,
    deepLPro: _deepLPro,
  );

  Future<void> _save() async {
    await globalDatabase.preferencesDao.saveTranslation(_current());
    if (!mounted) return;
    AppNotice.of(context).success(context.l10n.translationSettingsSaved);
    Navigator.of(context).pop();
  }

  Future<void> _test() async {
    final l10n = context.l10n;
    if (_testing) return;
    _dismissTestError?.call();
    _dismissTestError = null;
    final prefs = _current();
    if (!translationService.isConfigured(prefs)) {
      if (_engine == TranslationEngineId.offlineTranslator) {
        AppNotice.of(context).error(l10n.translationNotConfigured);
      } else {
        setState(() => _missingConfig = true);
      }
      return;
    }
    final lang = Localizations.localeOf(context).languageCode;
    final notices = AppNotice.of(context);
    setState(() => _testing = true);
    try {
      await translationService.testConnection(
        prefs: prefs,
        uiLanguageCode: lang,
      );
      if (!mounted) return;
      notices.success(l10n.translationTestSucceeded);
    } catch (e) {
      if (!mounted) return;
      _dismissTestError = notices.error(
        l10n.operationFailed,
        details: l10n.translationFailed('$e'),
        retry: () {
          if (mounted) unawaited(_test());
        },
      );
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  void dispose() {
    _dismissTestError?.call();
    _baseUrl.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (!_ready) {
      return const SizedBox(
        height: 160,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OptionField<TranslationEngineId>(
                tileIcon: Icons.translate,
                title: l10n.translationEngine,
                description: _engine == TranslationEngineId.offlineTranslator
                    ? l10n.translationOfflineTranslatorSummary
                    : l10n.translationEngineSummary,
                value: _engine,
                options: TranslationEngineId.values.where(
                  (id) =>
                      id != TranslationEngineId.offlineTranslator ||
                      offlineTranslatorSupported,
                ),
                label: (id) => translationEngineLabel(l10n, id),
                onChanged: (engine) => setState(() {
                  _missingConfig = false;
                  _engine = engine;
                  _restoreKey();
                }),
              ),
              if (_engine == TranslationEngineId.libreTranslate)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _baseUrl,
                    onChanged: (_) {
                      if (_missingConfig) {
                        setState(() => _missingConfig = false);
                      }
                      _restoreKey();
                    },
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: l10n.translationBaseUrl,
                      errorText: _missingConfig
                          ? l10n.translationNotConfigured
                          : null,
                      errorMaxLines: 4,
                      hintText: l10n.translationBaseUrlHint,
                      helperMaxLines: 4,
                      helperText: l10n.translationBaseUrlHelper,
                    ),
                  ),
                ),
              if (_engine == TranslationEngineId.deepL)
                SwitchListTile(
                  secondary: const Icon(Icons.cloud_outlined),
                  title: Text(l10n.translationDeepLPro),
                  subtitle: Text(l10n.translationDeepLProSummary),
                  value: _deepLPro,
                  onChanged: (v) => setState(() => _deepLPro = v),
                ),
              if (_engine != TranslationEngineId.offlineTranslator)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _apiKey,
                    onChanged: (key) {
                      if (_missingConfig &&
                          _engine == TranslationEngineId.deepL) {
                        setState(() => _missingConfig = false);
                      }
                      _keys[_service] = key;
                    },
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: l10n.translationApiKey,
                      errorText:
                          _missingConfig && _engine == TranslationEngineId.deepL
                          ? l10n.translationNotConfigured
                          : null,
                      errorMaxLines: 4,
                      helperMaxLines: 4,
                      helperText: _engine == TranslationEngineId.deepL
                          ? l10n.translationApiKeyRequired
                          : l10n.translationApiKeyOptional,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: FilledButton.tonal(
                  onPressed: _testing ? null : () => unawaited(_test()),
                  child: _testing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(l10n.translationTestConnection),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: FilledButton(
                  onPressed: _testing ? null : () => unawaited(_save()),
                  child: Text(l10n.save),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
