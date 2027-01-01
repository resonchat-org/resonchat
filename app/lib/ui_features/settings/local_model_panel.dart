// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/local_model_engine.dart';
import 'package:resonchat/translate/local_models.dart';
import 'package:resonchat/translate/translation_labels.dart';
import 'package:resonchat/translate/translation_models.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/overlays/confirmation_dialog.dart';

/// This picker selects what to download and test, not a global language
/// override. Chats retain their individual targets.
class LocalModelPanel extends StatefulWidget {
  const LocalModelPanel({required this.engine, super.key});

  final LocalModelEngine engine;

  @override
  State<LocalModelPanel> createState() => _LocalModelPanelState();
}

class _LocalModelPanelState extends State<LocalModelPanel> {
  LocalModelEngine get engine => widget.engine;
  late String _to = Localizations.localeOf(context).languageCode == 'zh'
      ? 'zh'
      : 'en';
  late String _from = _to == 'zh' ? 'en' : 'zh';
  bool _testing = false;
  final _failed = <TranslationModel>{};
  late Future<void> _scan = engine.refresh();

  Future<void> _download(TranslationModel model) async {
    setState(() => _failed.remove(model));
    try {
      await engine.download(model);
    } catch (e) {
      if (!mounted ||
          e is LocalModelException && e.error == LocalModelError.cancelled) {
        return;
      }
      setState(() => _failed.add(model));
      AppNotice.of(context).error(context.l10n.translationModelDownloadFailed);
    }
  }

  Future<void> _delete(TranslationModel model) async {
    final l = context.l10n;
    if (!await showConfirmationDialog(
          context,
          title: l.translationModelDelete(model.label),
          body: l.translationModelDeleteHint,
          actionLabel: l.deleteAction,
          destructive: true,
        ) ||
        !mounted) {
      return;
    }
    try {
      await engine.delete(model);
    } catch (_) {
      if (mounted) AppNotice.of(context).error(l.operationFailed);
    }
  }

  Future<void> _test() async {
    setState(() => _testing = true);
    try {
      await engine.testRoute(_from, _to);
      if (mounted) {
        AppNotice.of(context).success(context.l10n.translationTestSucceeded);
      }
    } catch (e) {
      if (mounted) {
        AppNotice.of(context).error(translationFailure(context.l10n, e));
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Widget _model(TranslationModel model) {
    final l = context.l10n;
    final installed = engine.installed(model);
    final bytes = engine.progress(model);
    final size = '${(model.bytes / 1000000).toStringAsFixed(1)} MB';
    final fraction = bytes == null ? null : bytes / model.bytes;
    return ListTile(
      title: Text(model.label),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$size (v${model.version})'),
          if (installed) Text(l.translationModelInstalled),
          if (fraction != null) ...[
            Text('${(fraction * 100).floor()}%'),
            LinearProgressIndicator(value: fraction),
          ],
        ],
      ),
      trailing: installed
          ? IconButton(
              tooltip: l.deleteAction,
              icon: const Icon(Icons.delete_outline),
              onPressed: _testing || engine.deleting(model)
                  ? null
                  : () => unawaited(_delete(model)),
            )
          : bytes != null
          ? IconButton(
              tooltip: l.cancel,
              icon: const Icon(Icons.close),
              onPressed: () => engine.cancel(model),
            )
          : FilledButton.tonal(
              onPressed: () => unawaited(_download(model)),
              child: Text(
                _failed.contains(model) ? l.retry : l.translationModelDownload,
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final options = kTranslateLanguages.map((lang) => lang.code);
    final route = modelRoute(_from, _to);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionField<String>(
          title: l.translationSourceLanguage,
          options: options,
          label: translateLanguageLabel,
          value: _from,
          onChanged: _testing
              ? null
              : (code) => setState(() {
                  if (code == _to) _to = _from;
                  _from = code;
                }),
        ),
        OptionField<String>(
          title: l.translationTargetLanguage,
          options: options,
          label: translateLanguageLabel,
          value: _to,
          onChanged: _testing
              ? null
              : (code) => setState(() {
                  if (code == _from) _from = _to;
                  _to = code;
                }),
        ),
        if (route.length > 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l.translationModelPivot),
          ),
        FutureBuilder<void>(
          future: _scan,
          builder: (context, scan) {
            if (scan.hasError) {
              return TextButton(
                onPressed: () => setState(() => _scan = engine.refresh()),
                child: Text(l.retry),
              );
            }
            if (scan.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            return ListenableBuilder(
              listenable: engine,
              builder: (context, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final model in route) _model(model),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: FilledButton.tonal(
                      onPressed:
                          !_testing &&
                              route.every(
                                (m) =>
                                    engine.installed(m) && !engine.deleting(m),
                              )
                          ? () => unawaited(_test())
                          : null,
                      child: Text(l.translationModelTest),
                    ),
                  ),
                  if (_testing) const LinearProgressIndicator(),
                  for (final model in translationModels)
                    if (!route.contains(model) &&
                        (engine.installed(model) ||
                            engine.progress(model) != null))
                      _model(model),
                ],
              ),
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(
            l.translationModelOrigin,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}
