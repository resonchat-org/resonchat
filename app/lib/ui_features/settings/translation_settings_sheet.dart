// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Message translation through an external service.
// Prefs in [globalDatabase]. Offline Translator is the Android app's binder API.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/offline_translator_engine.dart';
import 'package:resonchat/translate/openai_translation_engine.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_labels.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';

/// Translation form with engine, API key, DeepL Pro host, test connection.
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
  TranslationEngineId _engine = TranslationPrefs.defaults.engine;
  bool _deepLPro = false;
  bool _missingConfig = false;
  final _baseUrl = TextEditingController();
  final _apiKey = TextEditingController();
  final _model = TextEditingController();
  final _urls = <TranslationEngineId, String>{};
  final _models = <TranslationEngineId, String>{};

  bool get _usesUrl =>
      _engine == TranslationEngineId.libreTranslate || _engine.isOpenAi;
  bool get _usesApiKey => _engine == TranslationEngineId.deepL || _usesUrl;
  OpenAiTranslationConfig get _openAi => OpenAiTranslationConfig(
    baseUrl: _baseUrl.text,
    model: _model.text,
    apiKey: _apiKey.text,
  );

  // Never copy a key to another protocol or API root.
  final _keys = <(TranslationEngineId, String), String>{};
  (TranslationEngineId, String) get _service => (
    _engine,
    _engine.isOpenAi
        ? OpenAiTranslationConfig.apiRoot(_baseUrl.text)?.toString() ??
              _baseUrl.text.trim()
        : (_usesUrl ? _baseUrl.text.trim() : ''),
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
      _model.text = prefs.model;
      if (_usesApiKey) _keys[_service] = prefs.apiKey;
      _restoreKey();
      _ready = true;
    });
  }

  TranslationPrefs _current() => TranslationPrefs(
    engine: _engine,
    baseUrl: _baseUrl.text,
    model: _model.text,
    apiKey: _usesApiKey ? _apiKey.text : '',
    deepLPro: _deepLPro,
  );

  Future<void> _save() async {
    if (_engine.isOpenAi && !_openAi.isValid) {
      setState(() => _missingConfig = true);
      return;
    }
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
    _model.dispose();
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
                description: switch (_engine) {
                  TranslationEngineId.offlineTranslator =>
                    l10n.translationOfflineTranslatorSummary,
                  TranslationEngineId.libreTranslate =>
                    l10n.translationLibreTranslateSummary,
                  TranslationEngineId.deepL => l10n.translationEngineSummary,
                  TranslationEngineId.openAiChatCompletions ||
                  TranslationEngineId.openAiResponses =>
                    l10n.translationOpenAiSummary,
                },
                value: _engine,
                options: TranslationEngineId.values.where(
                  (id) => switch (id) {
                    TranslationEngineId.offlineTranslator =>
                      offlineTranslatorSupported,
                    _ => true,
                  },
                ),
                label: (id) => translationEngineLabel(l10n, id),
                onChanged: (engine) {
                  if (_testing) return;
                  setState(() {
                    _missingConfig = false;
                    _urls[_engine] = _baseUrl.text;
                    _models[_engine] = _model.text;
                    _engine = engine;
                    _baseUrl.text = _urls[engine] ?? '';
                    _model.text = _models[engine] ?? '';
                    _restoreKey();
                  });
                },
              ),
              if (_usesUrl)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _baseUrl,
                    enabled: !_testing,
                    onChanged: (_) => setState(() {
                      if (!_engine.isOpenAi) _missingConfig = false;
                      _restoreKey();
                    }),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: l10n.translationBaseUrl,
                      errorText: _missingConfig
                          ? (_engine.isOpenAi
                                ? (OpenAiTranslationConfig.apiRoot(
                                            _baseUrl.text,
                                          ) ==
                                          null
                                      ? l10n.translationOpenAiInvalidUrl
                                      : null)
                                : l10n.translationNotConfigured)
                          : null,
                      errorMaxLines: 4,
                      hintText: _engine.isOpenAi
                          ? OpenAiTranslationConfig.defaultBaseUrl
                          : l10n.translationBaseUrlHint,
                      helperMaxLines: 4,
                      helperText: _engine.isOpenAi
                          ? l10n.translationOpenAiUrlHelper
                          : l10n.translationBaseUrlHelper,
                    ),
                  ),
                ),
              if (_engine.isOpenAi)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _model,
                    enabled: !_testing,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) {
                      if (_missingConfig) setState(() {});
                    },
                    decoration: InputDecoration(
                      labelText: l10n.translationOpenAiModel,
                      errorText: _missingConfig && _model.text.trim().isEmpty
                          ? l10n.translationOpenAiModelRequired
                          : null,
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
              if (_usesApiKey)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _apiKey,
                    enabled: !_testing,
                    onChanged: (key) {
                      _keys[_service] = key;
                      if (_missingConfig &&
                          _engine == TranslationEngineId.deepL) {
                        setState(() => _missingConfig = false);
                      } else if (_missingConfig && _engine.isOpenAi) {
                        setState(() {});
                      }
                    },
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: l10n.translationApiKey,
                      errorText: !_missingConfig
                          ? null
                          : _engine.isOpenAi
                          ? (_openAi.keyIsValid
                                ? null
                                : l10n.translationOpenAiInvalidKey)
                          : (_engine == TranslationEngineId.deepL
                                ? l10n.translationNotConfigured
                                : null),
                      errorMaxLines: 4,
                      helperMaxLines: 4,
                      helperText:
                          _engine == TranslationEngineId.deepL ||
                              (_engine.isOpenAi && _openAi.requiresKey)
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
