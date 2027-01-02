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
import 'package:resonchat/ui_core/overlays/context_menu.dart';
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
    return;
  }
  if (!context.mounted || !choice.isHidden) return;
  final l10n = context.l10n;
  AppNotice.of(context).info(
    l10n.translationBarHidden,
    action: (
      label: l10n.undo,
      onPressed: () {
        if (context.mounted && controller.bar.state == TranslationBar.hidden) {
          unawaited(restoreTranslationBar(context, controller));
        }
      },
    ),
  );
}

Future<void> restoreTranslationBar(
  BuildContext context,
  ChatTranslations controller,
) => _save(context, controller, const ChatTranslationChoice.ask());

/// Nagram-style chat action: the label is the action, not a passive status.
class ChatTranslationBanner extends ConsumerWidget {
  const ChatTranslationBanner({super.key, required this.chatKey});
  final String chatKey;

  Future<void> _toggle(
    BuildContext context,
    ChatTranslations controller,
  ) async {
    if (controller.enabled) return restoreTranslationBar(context, controller);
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

  Future<void> _menu(
    BuildContext context,
    BuildContext anchor,
    ChatTranslations controller,
  ) async {
    final trigger = anchor.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject();
    final origin = trigger.localToGlobal(Offset.zero, ancestor: overlay);
    final l10n = context.l10n;
    final action = await showAppContextMenu<VoidCallback>(
      context,
      anchor: origin & trigger.size,
      overlayFromTop: true,
      semanticLabel: l10n.translation,
      entries: [
        AppMenuEntry(
          icon: Icons.settings_outlined,
          label: l10n.translationSettings,
          value: () => unawaited(showTranslationSettingsSheet(context)),
        ),
        AppMenuEntry(
          icon: Icons.visibility_off_outlined,
          label: l10n.hideTranslationBar,
          value: () => unawaited(
            _save(context, controller, const ChatTranslationChoice.hidden()),
          ),
        ),
      ],
    );
    if (context.mounted) action?.call();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = chatTranslationsProvider(chatKey);
    final controller = ref.watch(provider.notifier);
    final bar = ref.watch(provider.select((c) => c.bar));
    final enabled = bar.state == TranslationBar.enabled;
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final action = Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: bar.busy ? null : () => _toggle(context, controller),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(48, 6, 0, 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (bar.busy)
                      const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(Icons.translate, size: 20, color: scheme.primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        enabled ? l10n.showOriginal : l10n.autoTranslateChat,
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
        Builder(
          builder: (anchor) => IconButton(
            tooltip: MaterialLocalizations.of(context).showMenuTooltip,
            icon: const Icon(Icons.more_horiz),
            onPressed: bar.busy
                ? null
                : () => _menu(context, anchor, controller),
          ),
        ),
      ],
    );
    return MotionCollapse(
      visible: enabled || bar.state == TranslationBar.offer,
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
