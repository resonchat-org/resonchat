// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/polls.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';

Future<void> openPolls(
  BuildContext context,
  String key, {
  String? focus,
}) async {
  final session = sessionForChat(key);
  if (session is! MatrixSession) return;
  final polls = RoomPolls(session, localChat(key).id);
  await AppNavigator.of(
    context,
  ).openTaskForResult<void>(DesktopTask.polls, (_) => _PollsPage(polls, focus));
}

class _PollsPage extends StatefulWidget {
  const _PollsPage(this.polls, this.focus);
  final RoomPolls polls;
  final String? focus;
  @override
  State<_PollsPage> createState() => _PollsPageState();
}

class _PollsPageState extends State<_PollsPage> {
  late Future<List<MatrixPoll>> pending = widget.polls.list();
  final subs = <StreamSubscription<dynamic>>[];
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    final client = widget.polls.session.client;
    for (final stream in [
      client.onTimelineEvent.stream,
      client.onDecryptedTimelineEvent.stream,
    ]) {
      subs.add(
        stream.where(widget.polls.affectsPolls).listen((_) {
          debounce?.cancel();
          debounce = Timer(const Duration(milliseconds: 250), refresh);
        }),
      );
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    for (final sub in subs) {
      sub.cancel();
    }
    super.dispose();
  }

  void refresh() {
    if (mounted) setState(() => pending = widget.polls.list());
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: DesktopWindows.isTaskRoot(context) ? null : Text(l.pollList),
        actions: [
          IconButton(
            tooltip: l.refresh,
            onPressed: refresh,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: l.pollCreate,
            icon: const Icon(Icons.add),
            onPressed: () async {
              await showAdaptiveForm<void>(
                size: FormSize.large,
                context: context,
                builder: (_) => _NewPoll(widget.polls),
              );
              refresh();
            },
          ),
        ],
      ),
      body: FutureBuilder<List<MatrixPoll>>(
        future: pending,
        builder: (_, snapshot) {
          if (snapshot.hasError) return Center(child: Text(l.operationFailed));
          final list = snapshot.data;
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) {
            return ExpressiveEmptyState(
              icon: Icons.poll_outlined,
              title: l.noPolls,
            );
          }
          final sorted = [
            ...list.where((p) => p.event.eventId == widget.focus),
            ...list.where((p) => p.event.eventId != widget.focus),
          ];
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: sorted.length,
            itemBuilder: (_, i) {
              final poll = sorted[i];
              return _Ballot(
                widget.polls,
                poll,
                key: ValueKey(poll.event.eventId),
              );
            },
          );
        },
      ),
    );
  }
}

class _NewPoll extends StatefulWidget {
  const _NewPoll(this.polls);
  final RoomPolls polls;
  @override
  State<_NewPoll> createState() => _NewPollState();
}

class _NewPollState extends State<_NewPoll> {
  final options = ['', ''];
  String question = '';
  bool hidden = false, busy = false, failed = false;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final answers = options
        .map((v) => v.trim())
        .where((v) => v.isNotEmpty)
        .toList();
    final valid =
        question.isNotEmpty &&
        answers.length >= 2 &&
        answers.toSet().length == answers.length;
    return AdaptiveDialog(
      title: Text(l.pollCreate),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              enabled: !busy,
              autofocus: true,
              maxLength: 512,
              decoration: InputDecoration(labelText: l.pollQuestion),
              onChanged: (s) => setState(() => question = s.trim()),
            ),
            for (int i = 0; i < options.length; i++)
              TextField(
                enabled: !busy,
                maxLength: 200,
                decoration: InputDecoration(
                  labelText: l.pollOptionNumber(i + 1),
                  counterText: '',
                ),
                onChanged: (s) => setState(() => options[i] = s),
              ),
            if (options.length < 20)
              TextButton(
                onPressed: busy ? null : () => setState(() => options.add('')),
                child: Text(l.pollAddOption),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.pollHideResults),
              value: hidden,
              onChanged: busy ? null : (v) => setState(() => hidden = v),
            ),
            if (busy) const LinearProgressIndicator(),
            if (failed) Text(l.operationFailed),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: busy || !valid
              ? null
              : () async {
                  setState(() => busy = true);
                  try {
                    await MatrixPoll.create(
                      widget.polls.room,
                      question,
                      answers,
                      hidden,
                    );
                    if (context.mounted) Navigator.pop(context);
                  } catch (_) {
                    if (mounted) {
                      setState(() {
                        failed = true;
                        busy = false;
                      });
                    }
                  }
                },
          child: Text(l.create),
        ),
      ],
    );
  }
}

class _Ballot extends StatefulWidget {
  const _Ballot(this.polls, this.poll, {super.key});
  final RoomPolls polls;
  final MatrixPoll poll;
  @override
  State<_Ballot> createState() => _BallotState();
}

class _BallotState extends State<_Ballot> {
  late Future<PollResult> result = load();
  Set<String>? chosen;
  bool busy = false;
  Future<PollResult> load() => widget.polls.results(widget.poll);
  @override
  void didUpdateWidget(_Ballot old) {
    super.didUpdateWidget(old);
    if (old.poll != widget.poll) result = load();
  }

  Future<void> submit(bool close) async {
    if (busy) return;
    final l = context.l10n;
    if (close &&
        !await showConfirmationDialog(
          context,
          title: l.pollEnd,
          body: widget.poll.question,
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    try {
      if (close) {
        await widget.poll.end(l.pollClosed);
      } else {
        await widget.poll.vote(chosen!);
      }
      chosen = null;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.operationFailed)));
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          result = load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final poll = widget.poll, l = context.l10n;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(poll.question, style: Theme.of(context).textTheme.titleMedium),
            Text(poll.event.senderId),
            FutureBuilder<PollResult>(
              future: result,
              builder: (_, snapshot) {
                if (snapshot.hasError) return Text(l.operationFailed);
                final data = snapshot.data;
                if (data == null) return const LinearProgressIndicator();
                final selected = chosen ?? data.mine;
                return Column(
                  children: [
                    for (final e in poll.options.entries)
                      CheckboxListTile(
                        title: Text(e.value),
                        value: selected.contains(e.key),
                        secondary: data.counts.isEmpty
                            ? null
                            : Text('${data.counts[e.key]}'),
                        onChanged: busy || data.closed
                            ? null
                            : (v) => setState(() {
                                chosen = {...selected};
                                if (v == false) {
                                  chosen!.remove(e.key);
                                } else {
                                  if (poll.limit == 1) chosen!.clear();
                                  if (chosen!.length < poll.limit) {
                                    chosen!.add(e.key);
                                  }
                                }
                              }),
                      ),
                    if (data.closed)
                      Text(l.pollClosed)
                    else ...[
                      if (poll.hidden) Text(l.pollHideResults),
                      Wrap(
                        spacing: 12,
                        children: [
                          FilledButton(
                            onPressed: busy || chosen?.isNotEmpty != true
                                ? null
                                : () => submit(false),
                            child: Text(l.pollVote),
                          ),
                          if (poll.canEnd)
                            TextButton(
                              onPressed: busy ? null : () => submit(true),
                              child: Text(l.pollEnd),
                            ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
