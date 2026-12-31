// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/text_input_dialog.dart';
import 'package:resonchat/ui_core/widgets/search_filter.dart';
import 'package:resonchat/ui_core/widgets/search_scaffold.dart';
import 'package:resonchat/ui_core/widgets/timed_label.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/search_account_filter.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';
import 'package:resonchat/ui_features/chats/history_calendar.dart';

/// Only the destination crosses the search window boundary.
typedef SearchHit = ({String chatKey, String messageAnchor});

// Group the newest-first stream once. Changing dates only selects from this
// index and never changes the underlying query or the calendar counts.
typedef _HistoryIndex = ({
  List<MessageMatch> messages,
  Map<DateTime, List<MessageMatch>> days,
});

final _historyDays = Provider.autoDispose
    .family<AsyncValue<_HistoryIndex>, HistoryQuery>((ref, query) {
      return ref.watch(historySearchProvider(query)).whenData((messages) {
        final days = <DateTime, List<MessageMatch>>{};
        for (final message in messages) {
          final day = DateUtils.dateOnly(message.timestamp.toLocal());
          (days[day] ??= []).add(message);
        }
        return (messages: messages, days: days);
      });
    });

/// The full search page and the compact inbox share the same query and result
/// states. With no query each host displays its own initial content.
Widget? historyResults(
  WidgetRef ref, {
  required String needle,
  required String? account,
  required ValueChanged<SearchHit> onOpen,
  String? key,
  HistoryFilter filter = noFilter,
  Set<DateTime> selected = const {},
}) {
  if (needle.isEmpty && filter == noFilter) return null;
  final context = ref.context;
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final l = context.l10n;
  final results = ref.watch(
    _historyDays((needle: needle, key: key, account: account, filter: filter)),
  );
  void open(MessageMatch m) =>
      onOpen((chatKey: m.ref.key, messageAnchor: m.anchor));
  Widget status(String text) => Center(
    child: Text(
      text,
      style: theme.textTheme.bodyLarge?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    ),
  );
  return results.when(
    loading: () => status(l.searching),
    error: (e, _) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          l.searchFailed('$e'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(color: scheme.error),
        ),
      ),
    ),
    data: (index) {
      final days = index.days;
      if (days.isEmpty && selected.isEmpty) return status(l.noMessagesFound);
      final chats = ref.watch(searchableChatsProvider);
      final hits = selected.isEmpty
          ? index.messages
          : [
              for (final entry in days.entries)
                if (selected.contains(entry.key)) ...entry.value,
            ];
      return hits.isEmpty
          ? status(l.noMessagesFound)
          : ListView.builder(
              key: ValueKey(selected),
              primary: false,
              itemCount: hits.length,
              itemBuilder: (context, i) {
                final hit = hits[i];
                final chat = chats[hit.ref.key]?.chat;
                final title = chat?.conversationName ?? hit.ref.conversationId;
                final tile = ListTile(
                  leading: ChatAvatar(
                    hit.ref,
                    isGroup: chat?.isGroup ?? false,
                    title: title,
                    radius: 20,
                  ),
                  title: Text(
                    hit.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  subtitle: TimedLabel(
                    title,
                    TimeOfDay.fromDateTime(hit.timestamp.toLocal())
                        .format(context),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  onTap: () => open(hit),
                );
                final day = DateUtils.dateOnly(hit.timestamp.toLocal());
                final group = days[day]!;
                if (!identical(hit, group.first)) return tile;
                return Column(
                  children: [
                    Semantics(
                      header: true,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                MaterialLocalizations.of(context)
                                    .formatFullDate(day),
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                            // The inbox preview is capped and can end mid-day.
                            if (filter.allMatches)
                              Text(
                                l.messageCount(group.length),
                                style: theme.textTheme.labelMedium,
                              ),
                          ],
                        ),
                      ),
                    ),
                    tile,
                  ],
                );
              },
            );
    },
  );
}

/// The search page: a field, and the results.
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.chatJid,
    this.accountId,
    this.initial = '',
  });
  final String? accountId;
  final String initial;

  /// Restricts the search to one conversation when opened from inside a chat.
  final String? chatJid;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final _query = TextEditingController(text: widget.initial);
  late String _needle = widget.initial.trim();
  late String? _chatKey = widget.chatJid;
  late String? _accountId = widget.accountId;
  String sender = '';
  Set<DateTime> dates = const {};
  HistoryType type = HistoryType.any;
  bool remember = false;
  List<String> recent = [];
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    _history();
  }

  Future<void> _history() async {
    final (:enabled, queries: list) = await globalDatabase.recentActivityDao
        .searchHistory();
    if (mounted) {
      setState(() {
        remember = enabled;
        recent = list;
      });
    }
  }

  Future<void> _save() async {
    await globalDatabase.recentActivityDao.rememberQuery(_query.text);
    if (mounted) await _history();
  }

  void _setQuery(String value) {
    debounce?.cancel();
    _query.text = value;
    setState(() => _needle = value.trim());
  }

  @override
  void dispose() {
    debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _openHit(SearchHit hit) {
    unawaited(_save());
    // The caller owns the transcript, even after the scope chip was cleared.
    if (widget.chatJid != null) {
      DesktopWindows.finish(context, hit);
      return;
    }
    openChat(context, hit.chatKey, focusMessageAnchor: hit.messageAnchor);
  }

  HistoryFilter get _filter =>
      (sender: sender, start: null, end: null, type: type, allMatches: true);

  Future<void> _pickDates() async {
    FocusScope.of(context).unfocus();
    final needle = _query.text.trim();
    debounce?.cancel();
    if (needle != _needle) setState(() => _needle = needle);
    final query = (
      needle: needle,
      key: _chatKey,
      account: _accountId,
      filter: _filter,
    );
    final value = await showAdaptiveForm<Set<DateTime>>(
      context: context,
      builder: (_) => _DateFilterDialog(query: query, initial: dates),
    );
    if (mounted && value != null) setState(() => dates = value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inWindow = DesktopWindows.isTaskRoot(context);
    final chatKey = _chatKey;
    final editableScope = inWindow || widget.chatJid == null;
    final criteria = [
      sender.isNotEmpty,
      dates.isNotEmpty,
      type != HistoryType.any,
    ].where((enabled) => enabled).length;
    final active =
        criteria +
        (editableScope && chatKey != null ? 1 : 0) +
        (editableScope && _accountId != null ? 1 : 0);
    final results = historyResults(
      ref,
      needle: _needle,
      key: chatKey,
      account: _accountId,
      filter: _needle.isEmpty && criteria == 0 ? noFilter : _filter,
      onOpen: _openHit,
      selected: dates,
    );
    final labels = {
      HistoryType.any: l10n.filterAny,
      HistoryType.text: l10n.text,
      HistoryType.image: l10n.images,
      HistoryType.audio: l10n.audio,
      HistoryType.video: l10n.videos,
      HistoryType.file: l10n.files,
      HistoryType.link: l10n.links,
    };
    return SearchScaffold(
      query: _query,
      hint: chatKey == null ? l10n.searchMessages : l10n.searchInChat,
      autofocus: true,
      onClear: () => _setQuery(''),
      onSubmitted: (v) {
        _setQuery(v);
        unawaited(_save());
      },
      onChanged: (value) {
        debounce?.cancel();
        debounce = Timer(
          const Duration(milliseconds: 250),
          () => setState(() => _needle = value.trim()),
        );
      },
      activeFilters: active,
      onReset: () => setState(() {
        if (editableScope) {
          _chatKey = null;
          _accountId = null;
        }
        sender = '';
        dates = const {};
        type = HistoryType.any;
      }),
      filters: [
        if (editableScope)
          SearchFilterButton(
            chatKey == null
                ? l10n.filterConversation
                : ref.watch(
                        searchableChatsProvider.select(
                          (chats) => chats[chatKey]?.chat.conversationName,
                        ),
                      ) ??
                      l10n.searchInChat,
            onPressed: () async {
              final chat = await pickConversation(
                context,
                accountId: _accountId,
              );
              if (mounted && chat != null) {
                setState(() => _chatKey = chat.ref.key);
              }
            },
            onClear: chatKey == null
                ? null
                : () => setState(() => _chatKey = null),
          ),
        if (editableScope && (chatKey == null || _accountId != null))
          ?searchAccountFilter(
            ref,
            _accountId,
            (id) => setState(() {
              if (id != null &&
                  chatKey != null &&
                  ChatRef.tryParse(chatKey)?.accountId != id) {
                _chatKey = null;
              }
              _accountId = id;
            }),
          ),
        SearchFilterButton(
          sender.isEmpty ? l10n.filterSender : sender,
          leading: const Icon(Icons.person_outline, size: 18),
          dropdown: false,
          onClear: sender.isEmpty ? null : () => setState(() => sender = ''),
          onPressed: () async {
            final value = await showTextInputDialog(
              context,
              l10n.filterSender,
              initialValue: sender,
            );
            if (value != null && mounted) {
              setState(() => sender = value);
            }
          },
        ),
        SearchFilterButton(
          historyDateLabel(context, dates),
          dropdown: false,
          leading: const Icon(Icons.calendar_month_outlined, size: 18),
          onClear: dates.isEmpty
              ? null
              : () => setState(() => dates = const {}),
          onPressed: _pickDates,
        ),
        SearchTypeFilter(
          value: type,
          unfiltered: HistoryType.any,
          labels: labels,
          title: l10n.filterType,
          showTitleWhenEmpty: true,
          onChanged: (t) => setState(() => type = t),
        ),
      ],
      child:
          results ??
          ListView(
            children: [
              SwitchListTile(
                title: Text(l10n.rememberQueries),
                value: remember,
                onChanged: (v) async {
                  await globalDatabase.recentActivityDao.enableSearches(v);
                  await _history();
                },
              ),
              if (recent.isNotEmpty)
                ListTile(
                  title: Text(l10n.recentQueries),
                  trailing: TextButton(
                    onPressed: () async {
                      await globalDatabase.recentActivityDao.clearSearches();
                      await _history();
                    },
                    child: Text(l10n.clear),
                  ),
                ),
              for (final text in recent)
                ListTile(
                  leading: const Icon(Icons.history),
                  title: Text(text),
                  onTap: () => _setQuery(text),
                ),
            ],
          ),
    );
  }
}

/// Edits stay on the modal route until the user confirms. The results page
/// and picker share the same history stream, including its day counts.
class _DateFilterDialog extends ConsumerStatefulWidget {
  const _DateFilterDialog({required this.query, required this.initial});
  final HistoryQuery query;
  final Set<DateTime> initial;

  @override
  ConsumerState<_DateFilterDialog> createState() => _DateFilterDialogState();
}

class _DateFilterDialogState extends ConsumerState<_DateFilterDialog> {
  late Set<DateTime> _draft = widget.initial;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final results = ref.watch(_historyDays(widget.query));
    return AdaptiveDialog(
      title: Text(
        _draft.isEmpty ? l.filterDate : l.calendarDays(_draft.length),
      ),
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      content: results.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) =>
            Text(l.searchFailed('$error'), textAlign: TextAlign.center),
        data: (index) {
          if (index.days.isEmpty && _draft.isEmpty) {
            return Text(l.noMessagesFound, textAlign: TextAlign.center);
          }
          return HistoryCalendar(
            counts: index.days.map((day, group) => MapEntry(day, group.length)),
            selected: _draft,
            onChanged: (days) => setState(() => _draft = days),
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: _draft.isEmpty
              ? null
              : () => setState(() => _draft = const {}),
          child: Text(l.clear),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _draft),
          child: Text(l.done),
        ),
      ],
    );
  }
}
