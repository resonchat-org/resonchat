// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// External message translation (DeepL / Offline Translator / On-device).
// Prefs in [globalDatabase]. Offline Translator is the Android app's binder API.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/local_translation.dart';
import 'package:resonchat/translate/offline_translator_engine.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_labels.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_features/settings/local_model_panel.dart';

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
  bool _hasLocal = false;
  bool _testing = false;
  VoidCallback? _dismissTestError;
  TranslationEngineId _engine = TranslationEngineId.deepL;
  bool _deepLPro = false;
  bool _missingConfig = false;
  final _apiKey = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await globalDatabase.preferencesDao.loadTranslation();
    final available = await localModelEngine?.supported ?? false;
    if (!mounted) return;
    setState(() {
      _hasLocal = available;
      _engine = prefs.engine;
      _deepLPro = prefs.deepLPro;
      _apiKey.text = prefs.apiKey;
      _ready = true;
    });
  }

  TranslationPrefs _current() => TranslationPrefs(
    engine: _engine,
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
                description: switch (_engine) {
                  TranslationEngineId.localModel =>
                    _hasLocal
                        ? l10n.translationLocalDescription
                        : l10n.translationModelUnsupported,
                  TranslationEngineId.offlineTranslator =>
                    l10n.translationOfflineTranslatorSummary,
                  _ => l10n.translationEngineSummary,
                },
                value: _engine,
                options: TranslationEngineId.values.where(
                  (id) => switch (id) {
                    TranslationEngineId.localModel => _hasLocal,
                    TranslationEngineId.offlineTranslator =>
                      offlineTranslatorSupported,
                    _ => true,
                  },
                ),
                label: (id) => translationEngineLabel(l10n, id),
                onChanged: (engine) => setState(() {
                  _missingConfig = false;
                  _engine = engine;
                }),
              ),
              if (_engine == TranslationEngineId.deepL)
                SwitchListTile(
                  secondary: const Icon(Icons.cloud_outlined),
                  title: Text(l10n.translationDeepLPro),
                  subtitle: Text(l10n.translationDeepLProSummary),
                  value: _deepLPro,
                  onChanged: (v) => setState(() => _deepLPro = v),
                ),
              if (_engine == TranslationEngineId.localModel && _hasLocal)
                LocalModelPanel(engine: localModelEngine!),
              if (_engine == TranslationEngineId.deepL)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _apiKey,
                    onChanged: (_) {
                      if (_missingConfig) {
                        setState(() => _missingConfig = false);
                      }
                    },
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: l10n.translationApiKey,
                      errorText: _missingConfig
                          ? l10n.translationNotConfigured
                          : null,
                      errorMaxLines: 4,
                      helperMaxLines: 4,
                      helperText: l10n.translationApiKeyRequired,
                    ),
                  ),
                ),
              if (_engine != TranslationEngineId.localModel)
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
