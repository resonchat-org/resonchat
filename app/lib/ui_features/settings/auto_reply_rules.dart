// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Auto-reply rules. Order is the match order; drag a row to change it.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/settings/auto_reply_viewmodel.dart';

class AutoReplyRules extends ConsumerStatefulWidget {
  const AutoReplyRules({super.key});

  @override
  ConsumerState<AutoReplyRules> createState() => _AutoReplyRulesState();
}

class _AutoReplyRulesState extends ConsumerState<AutoReplyRules> {
  AutoReplyViewModel get model => ref.read(autoReplyProvider.notifier);
  Future<void> _edit({AutoReplyRule? existing}) async {
    final result = await showModalBottomSheet<_RuleResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _RuleSheet(existing: existing),
    );
    if (result == null || !mounted) return;
    await model.edit(existing?.id ?? result.rule!.id, result.rule);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final state = ref.watch(autoReplyProvider);
    final config = state.value;
    final rules = config?.rules ?? const <AutoReplyRule>[];
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        tooltip: l10n.autoReplyAdd,
        onPressed: config != null ? () => unawaited(_edit()) : null,
        child: const Icon(Icons.add),
      ),
      body: state.hasError
          ? Center(
              child: TextButton(
                onPressed: () => ref.invalidate(autoReplyProvider),
                child: Text(l10n.retry),
              ),
            )
          : config == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.quickreply_outlined),
                  title: Text(
                    config.enabled
                        ? l10n.autoReplyRuleCount(rules.length)
                        : l10n.autoReplyEnabled,
                  ),
                  subtitle: Text(l10n.autoReplyEnabledSummary),
                  value: config.enabled,
                  onChanged: model.enable,
                ),
                Expanded(
                  child: rules.isEmpty
                      ? Center(
                          child: Text(
                            l10n.autoReplyNone,
                            style: TextStyle(color: tg.textSecondary),
                          ),
                        )
                      : ReorderableListView.builder(
                          buildDefaultDragHandles: false,
                          itemCount: rules.length,
                          onReorderItem: model.reorder,
                          itemBuilder: (context, index) {
                            final rule = rules[index];
                            return ListTile(
                              key: ValueKey(rule.id),
                              title: Text(
                                rule.pattern,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                rule.reply,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: ReorderableDragStartListener(
                                index: index,
                                child: Icon(
                                  Icons.drag_handle,
                                  color: tg.textSecondary,
                                ),
                              ),
                              onTap: () => unawaited(_edit(existing: rule)),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

class _RuleResult {
  const _RuleResult.save(this.rule);
  const _RuleResult.delete() : rule = null;
  final AutoReplyRule? rule;
}

class _RuleSheet extends StatefulWidget {
  const _RuleSheet({this.existing});

  final AutoReplyRule? existing;

  @override
  State<_RuleSheet> createState() => _RuleSheetState();
}

class _RuleSheetState extends State<_RuleSheet> {
  late final TextEditingController _pattern;
  late final TextEditingController _reply;
  var _invalid = false;

  @override
  void initState() {
    super.initState();
    _pattern = TextEditingController(text: widget.existing?.pattern ?? '');
    _reply = TextEditingController(text: widget.existing?.reply ?? '');
  }

  @override
  void dispose() {
    _pattern.dispose();
    _reply.dispose();
    super.dispose();
  }

  String? _replyError(AppLocalizations l10n) {
    if (!_invalid) return null;
    final reply = _reply.text.trim();
    if (reply.isEmpty) return l10n.autoReplyTextRequired;
    if (!autoReplyWithinLimit(reply)) {
      return l10n.autoReplyLengthLimit(autoReplyMaxChars);
    }
    return null;
  }

  void _save() {
    final pattern = _pattern.text;
    final reply = _reply.text.trim();
    if (!isAutoReplyPatternValid(pattern) ||
        reply.isEmpty ||
        !autoReplyWithinLimit(reply)) {
      setState(() => _invalid = true);
      return;
    }
    final existing = widget.existing;
    Navigator.pop(
      context,
      _RuleResult.save(
        AutoReplyRule(
          id: existing?.id ?? '${DateTime.now().microsecondsSinceEpoch}',
          pattern: pattern,
          reply: reply,
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final l10n = context.l10n;
    final ok = await showConfirmationDialog(
      context,
      title: l10n.autoReplyDeleteConfirm,
      actionLabel: l10n.deleteAction,
      destructive: true,
    );
    if (!ok || !mounted) return;
    Navigator.pop(context, const _RuleResult.delete());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final existing = widget.existing != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            existing ? l10n.autoReplyEdit : l10n.autoReplyAdd,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pattern,
            autofocus: true,
            decoration: InputDecoration(
              labelText: l10n.autoReplyPattern,
              errorText: _invalid && !isAutoReplyPatternValid(_pattern.text)
                  ? l10n.autoReplyPatternInvalid
                  : null,
            ),
            onChanged: (_) {
              if (_invalid) setState(() {});
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reply,
            minLines: 2,
            maxLines: 5,
            onChanged: (_) {
              if (_invalid) setState(() {});
            },
            decoration: InputDecoration(
              labelText: l10n.reply,
              helperText: l10n.autoReplyLengthLimit(autoReplyMaxChars),
              errorText: _replyError(l10n),
            ),
          ),
          if (existing) ...[
            const SizedBox(height: 8),
            TextButton(onPressed: _delete, child: Text(l10n.deleteAction)),
          ],
          const SizedBox(height: 8),
          FilledButton(onPressed: _save, child: Text(l10n.save)),
        ],
      ),
    );
  }
}
