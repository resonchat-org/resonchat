// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/message_schedule.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chat/tracking_dialog.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/security/xmpp/track_dialogs.dart';
import 'package:resonchat/ui_features/settings/auto_reply_rules.dart';

typedef _Task = ({AccountSession session, ScheduledMessage message});

final _tasks = StreamProvider<List<_Task>>((ref) {
  final sessions = ref.watch(activeSessionsProvider);
  return mergeAccountRows(
    sessions.map(
      (s) => s.outbox.schedule.watch().map(
        (messages) => [
          for (final message in messages) (session: s, message: message),
        ],
      ),
    ),
    (a, b) => a.message.at.compareTo(b.message.at),
  );
});

// The desktop window is a singleton. Reviewing a reminder should select the
// scheduled tab even when the window was already open on auto-reply.
class _WindowTabs extends GlobalObjectKey {
  const _WindowTabs(DesktopWindowsState super.value);
}

class AutomationPage extends StatelessWidget {
  const AutomationPage({super.key, this.review = false});
  final bool review;

  static void reviewScheduled(DesktopWindowsState windows) {
    final tabs = _WindowTabs(windows).currentContext;
    if (tabs != null) DefaultTabController.of(tabs).animateTo(1);
  }

  @override
  Widget build(BuildContext context) {
    final windows = DesktopWindows.maybeOf(context);
    final l = context.l10n;
    final tabs = TabBar(
      key: windows == null ? null : _WindowTabs(windows),
      tabs: [
        Tab(text: l.autoReply),
        Tab(text: l.scheduledMessages),
      ],
    );
    return DefaultTabController(
      length: 2,
      initialIndex: review ? 1 : 0,
      child: Scaffold(
        appBar: windows == null
            ? AppBar(title: Text(l.automatedSending), bottom: tabs)
            : tabs,
        body: const TabBarView(children: [AutoReplyRules(), _Schedules()]),
      ),
    );
  }
}

/// Inside the app lock. Never put account names or message text on the banner.
class ScheduleReminder extends ConsumerStatefulWidget {
  const ScheduleReminder({
    super.key,
    required this.navigatorKey,
    required this.child,
  });
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  @override
  ConsumerState<ScheduleReminder> createState() => _ScheduleReminderState();
}

class _ScheduleReminderState extends ConsumerState<ScheduleReminder> {
  bool _reviewing = false;

  @override
  Widget build(BuildContext context) {
    final pending = ref.watch(
      _tasks.select(
        (tasks) =>
            tasks.value?.where((t) => t.message.needsConfirmation).length ?? 0,
      ),
    );
    final l = context.l10n;
    return Column(
      children: [
        if (pending > 0 && !_reviewing)
          Material(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(child: Text(l.scheduleReview(pending))),
                    TextButton(
                      onPressed: () async {
                        final nav = widget.navigatorKey.currentState;
                        if (nav == null) return;
                        setState(() => _reviewing = true);
                        try {
                          await AppNavigator(nav).openAutomation(review: true);
                        } finally {
                          if (mounted) setState(() => _reviewing = false);
                        }
                      },
                      child: Text(l.viewAction),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(key: const ValueKey('app'), child: widget.child),
      ],
    );
  }
}

String _repeatLabel(AppLocalizations l, ScheduleRepeat repeat) =>
    switch (repeat) {
      ScheduleRepeat.once => l.scheduleOnce,
      ScheduleRepeat.daily => l.scheduleDaily,
      ScheduleRepeat.weekly => l.scheduleWeekly,
      ScheduleRepeat.monthly => l.scheduleMonthly,
    };

String _date(BuildContext context, DateTime at) =>
    '${MaterialLocalizations.of(context).formatFullDate(at)}  ${TimeOfDay.fromDateTime(at).format(context)}';

class _Schedules extends ConsumerWidget {
  const _Schedules();

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final target = await showDialog<AccountChat>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (context, ref, _) {
          final active = ref.watch(chatsProvider);
          final archived = ref.watch(archivedChatsProvider);
          final chats = {
            for (final row in [...?active.value, ...?archived.value])
              row.ref: row,
          }.values.toList();
          final l = context.l10n;
          return AlertDialog(
            title: Text(l.selectConversation),
            content: SizedBox(
              width: 440,
              height: 380,
              child: chats.isEmpty
                  ? Center(
                      child: active.isLoading || archived.isLoading
                          ? const CircularProgressIndicator()
                          : active.hasError || archived.hasError
                          ? TextButton(
                              onPressed: () {
                                if (active.hasError) {
                                  ref.invalidate(chatsProvider);
                                }
                                if (archived.hasError) {
                                  ref.invalidate(archivedChatsProvider);
                                }
                              },
                              child: Text(l.retry),
                            )
                          : Text(l.noConversationsYet),
                    )
                  : ListView.builder(
                      itemCount: chats.length,
                      itemBuilder: (context, index) {
                        final row = chats[index];
                        return ListTile(
                          title: Text(
                            row.chat.conversationName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${row.account.userId} · ${row.chat.id}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => Navigator.pop(ctx, row),
                        );
                      },
                    ),
            ),
          );
        },
      ),
    );
    if (target == null || !context.mounted) return;
    final session = ref.read(accountSessionProvider(target.account.id));
    if (session == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.noAccountReady)));
      return;
    }
    await editScheduledMessage(context, session, target.chat.id);
  }

  Future<void> _review(BuildContext context, _Task task) async {
    final l = context.l10n;
    final m = task.message;
    if (!await showConfirmationDialog(
          context,
          title: l.scheduleSendNow,
          actionLabel: l.scheduleSendNow,
          body:
              '${task.session.account.userId} → ${m.chat}\n${_date(context, m.at)}\n\n${m.text}',
        ) ||
        !context.mounted) {
      return;
    }
    final box = task.session.outbox;
    var ok = false;
    try {
      ok = await box.schedule.confirm(m, sendConfirmation(context));
    } catch (_) {
      // Leave the original task available for review.
    }
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(box.online ? l.messageNotSent : l.notConnectedTryAgain),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        heroTag: 'schedule',
        tooltip: l.scheduleMessage,
        onPressed: () => _add(context, ref),
        child: const Icon(Icons.add),
      ),
      body: ref
          .watch(_tasks)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => Center(
              child: TextButton(
                onPressed: () => ref.invalidate(_tasks),
                child: Text(l.retry),
              ),
            ),
            data: (tasks) => ListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: tasks.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return ListTile(
                    title: tasks.isEmpty ? Text(l.noScheduledMessages) : null,
                    subtitle: Text(l.scheduleHint),
                  );
                }
                final task = tasks[index - 1];
                final m = task.message;
                final session = task.session;
                return ListTile(
                  leading: Icon(
                    m.needsConfirmation
                        ? Icons.pending_actions
                        : m.repeat == ScheduleRepeat.once
                        ? Icons.schedule
                        : Icons.repeat,
                  ),
                  title: Text(
                    '${m.needsConfirmation ? l.schedulePending : _repeatLabel(l, m.repeat)} · ${_date(context, m.at)}',
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${session.account.userId} → ${m.chat}'),
                      Text(
                        m.text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (m.needsConfirmation)
                        FilledButton.tonal(
                          onPressed: () => _review(context, task),
                          child: Text(l.scheduleSendNow),
                        ),
                    ],
                  ),
                  onTap: () => editScheduledMessage(
                    context,
                    session,
                    m.chat,
                    existing: m,
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: l.deleteAction,
                    onPressed: () async {
                      if (!await showConfirmationDialog(
                        context,
                        title: m.repeat == ScheduleRepeat.once
                            ? l.scheduleDelete
                            : l.scheduleDeleteSeries,
                        actionLabel: l.deleteAction,
                        destructive: true,
                      )) {
                        return;
                      }
                      try {
                        await session.outbox.schedule.delete(m);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(l.scheduleFailed)),
                          );
                        }
                      }
                    },
                  ),
                );
              },
            ),
          ),
    );
  }
}

Future<bool> editScheduledMessage(
  BuildContext context,
  AccountSession session,
  String chat, {
  String initial = '',
  ScheduledMessage? existing,
}) async {
  final l = context.l10n;
  final now = DateTime.now();
  var at = existing?.at ?? now;
  if (!at.isAfter(now)) {
    at = DateTime(now.year, now.month, now.day, now.hour, now.minute + 5);
  }
  var text = existing?.text ?? initial;
  var repeat = existing?.repeat ?? ScheduleRepeat.once;
  var busy = false;
  String? error;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (context, update) {
            Future<void> pick() async {
              final today = DateUtils.dateOnly(DateTime.now());
              final date = await showDatePicker(
                context: context,
                firstDate: today,
                lastDate: DateTime(9999, 12, 31),
                initialDate: at.isBefore(today) ? today : at,
              );
              if (date == null || !context.mounted) return;
              final time = await showTimePicker(
                context: context,
                initialTime: TimeOfDay.fromDateTime(at),
              );
              if (time == null || !context.mounted) return;
              update(() {
                at = DateTime(
                  date.year,
                  date.month,
                  date.day,
                  time.hour,
                  time.minute,
                );
                error = null;
              });
            }

            Future<void> save() async {
              if (busy || text.trim().isEmpty) return;
              if (!at.isAfter(DateTime.now())) {
                update(() => error = l.scheduleFuture);
                return;
              }
              update(() => busy = true);
              try {
                final body = await prepareBodyForSend(context, text);
                if (body == null || !context.mounted) return;
                final saved = await session.outbox.scheduleText(
                  chat,
                  body,
                  at,
                  l,
                  replacing: existing,
                  repeat: repeat,
                  confirm: sendConfirmation(context),
                );
                if (saved && context.mounted) Navigator.pop(ctx, true);
              } catch (_) {
                error = at.isAfter(DateTime.now())
                    ? l.scheduleFailed
                    : l.scheduleFuture;
              } finally {
                if (context.mounted) update(() => busy = false);
              }
            }

            return PopScope(
              canPop: !busy,
              child: AlertDialog(
                title: Text(l.scheduleMessage),
                scrollable: true,
                content: SizedBox(
                  width: 420,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${session.account.userId} → $chat'),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.schedule),
                        title: Text(l.scheduleTime),
                        subtitle: Text(_date(context, at)),
                        onTap: busy ? null : pick,
                      ),
                      DropdownButtonFormField<ScheduleRepeat>(
                        isExpanded: true,
                        initialValue: repeat,
                        decoration: InputDecoration(
                          labelText: l.scheduleRepeat,
                          helperText: switch (repeat) {
                            ScheduleRepeat.once => null,
                            ScheduleRepeat.monthly =>
                              '${l.scheduleMonthlyHint} ${l.scheduleIndependent}',
                            _ => l.scheduleIndependent,
                          },
                          helperMaxLines: 3,
                        ),
                        items: [
                          for (final option in ScheduleRepeat.values)
                            DropdownMenuItem(
                              value: option,
                              child: Text(
                                _repeatLabel(l, option),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: busy
                            ? null
                            : (value) => update(() => repeat = value!),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        initialValue: text,
                        enabled: !busy,
                        minLines: 2,
                        maxLines: 6,
                        onChanged: (value) => update(() {
                          text = value;
                          error = null;
                        }),
                        decoration: InputDecoration(
                          hintText: l.messageComposerHint,
                          errorText: error,
                          errorMaxLines: 3,
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: busy ? null : () => Navigator.pop(ctx),
                    child: Text(l.cancel),
                  ),
                  FilledButton(
                    onPressed: busy || text.trim().isEmpty ? null : save,
                    child: Text(l.save),
                  ),
                ],
              ),
            );
          },
        ),
      ) ??
      false;
}
