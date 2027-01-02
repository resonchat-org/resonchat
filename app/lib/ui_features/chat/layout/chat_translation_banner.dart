// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/translate/openai_translation_engine.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_labels.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_features/chat/chat_translations.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';
import 'package:resonchat/ui_features/settings/translation_settings_sheet.dart';

Future<void> _save(
  BuildContext context,
  ChatTranslations controller,
  ChatTranslationChoice choice,
) async {
  try {
    await controller.choose(choice);
  } catch (_) {
    if (context.mounted) {
      AppNotice.of(context).error(context.l10n.operationFailed);
    }
  }
}

Future<void> enableChatTranslation(
  BuildContext context,
  ChatTranslations controller,
) async {
  if (controller.enabled || controller.busy) return;
  final prefs = controller.configured;
  if (prefs == null) return showTranslationSettingsSheet(context);
  if (prefs.engine != TranslationEngineId.offlineTranslator) {
    final l10n = context.l10n;
    final label = translationEngineLabel(l10n, prefs.engine);
    final endpoint = prefs.engine.isOpenAi
        ? OpenAiTranslationConfig.apiRoot(prefs.baseUrl)
        : prefs.engine == TranslationEngineId.libreTranslate
        ? Uri.tryParse(prefs.baseUrl)
        : null;
    final service = endpoint != null && endpoint.host.isNotEmpty
        ? '$label (${endpoint.host})'
        : label;
    final agreed = await showAdaptiveForm<bool>(
      context: context,
      size: FormSize.confirmation,
      builder: (ctx) => AdaptiveDialog(
        title: Text(l10n.autoTranslateChat),
        content: Text(l10n.autoTranslationConsent(service)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.enableAutoTranslation),
          ),
        ],
      ),
    );
    if (agreed != true ||
        !context.mounted ||
        controller.configured?.revision != prefs.revision) {
      return;
    }
  }
  await _save(
    context,
    controller,
    ChatTranslationChoice.enabled(prefs.revision),
  );
}

class ChatTranslationBanner extends ConsumerWidget {
  const ChatTranslationBanner({super.key, required this.chatKey});
  final String chatKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = chatTranslationsProvider(chatKey);
    final controller = ref.watch(provider.notifier);
    final enabled = ref.watch(provider.select((c) => c.enabled));
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final action = Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => _save(
              context,
              controller,
              const ChatTranslationChoice.disabled(),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(48, 6, 0, 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.translate, size: 20, color: scheme.primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        l10n.showOriginal,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: l10n.translationSettings,
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => unawaited(showTranslationSettingsSheet(context)),
        ),
      ],
    );
    return MotionCollapse(
      visible: enabled,
      child: AppLayout.isDesktop
          ? Material(color: scheme.surfaceContainerLow, child: action)
          : Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: GlassPanel(
                radius: 24,
                fill: chatBarGlassFill(scheme),
                child: action,
              ),
            ),
    );
  }
}
