// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/persistence/recent_searches.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/timed_label.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';
import 'package:resonchat/ui_features/chats/history_calendar.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';
import 'package:resonchat/ui_features/search_scaffold.dart';

/// Only the destination crosses the search window boundary.
typedef SearchHit = ({String chatKey, String messageAnchor});

/// The full search page and the compact inbox share the same query and result
/// states. With no query each host displays its own initial content.
Widget? historyResults(
  WidgetRef ref, {
  required String needle,
  required String? account,
  required ValueChanged<SearchHit> onOpen,
  String? key,
  HistoryFilter filter = noFilter,
}) {
  if (needle.isEmpty && filter == noFilter) return null;
  final context = ref.context;
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final l = context.l10n;
  final results = ref.watch(
    historySearchProvider((
      needle: needle,
      key: key,
      account: account,
      filter: filter,
    )),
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
    data: (messages) {
      if (filter.calendar) return HistoryCalendar(messages, open);
      if (messages.isEmpty) return status(l.noMessagesFound);
      final chats = ref.watch(searchableChatsProvider);
      return ListView.builder(
        itemCount: messages.length,
        itemBuilder: (context, i) {
          final hit = messages[i];
          final title =
              chats[hit.ref.key]?.chat.conversationName ??
              hit.ref.conversationId;
          return ListTile(
            leading: CircleAvatar(
              backgroundColor: scheme.secondaryContainer,
              foregroundColor: scheme.onSecondaryContainer,
              child: Text(
                title.isEmpty ? '?' : title.characters.first.toUpperCase(),
              ),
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
              TimeOfDay.fromDateTime(hit.timestamp.toLocal()).format(context),
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            onTap: () => open(hit),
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
    this.calendar = false,
  });
  final String? accountId;
  final String initial;
  final bool calendar;

  /// Restricts the search to one conversation when opened from inside a chat.
  final String? chatJid;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final _query = TextEditingController(text: widget.initial);
  late String _needle = widget.initial.trim();
  late bool calendar = widget.calendar;
  late String? _chatKey = widget.chatJid;
  late String? _accountId = widget.accountId;
  String sender = '';
  DateTimeRange? dates;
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
    final (:enabled, queries: list) = await appPrefs.searchHistory();
    if (mounted) {
      setState(() {
        remember = enabled;
        recent = list;
      });
    }
  }

  Future<void> _save() async {
    await appPrefs.rememberQuery(_query.text);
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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final inWindow = DesktopWindows.isTaskRoot(context);
    final chatKey = _chatKey;

    final filter = (
      sender: sender,
      start: dates?.start,
      end: dates == null ? null : DateUtils.addDaysToDate(dates!.end, 1),
      type: type,
      calendar: calendar,
    );
    final results = historyResults(
      ref,
      needle: _needle,
      key: chatKey,
      account: _accountId,
      filter: filter,
      onOpen: _openHit,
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
    final datesLabel = MaterialLocalizations.of(context).formatCompactDate;
    return SearchScaffold(
      query: _query,
      hint: chatKey == null ? l10n.searchMessages : l10n.searchInChat,
      autofocus: !widget.calendar,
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
      actions: [
        if (chatKey != null)
          IconButton(
            icon: Icon(calendar ? Icons.list : Icons.calendar_month),
            tooltip: l10n.searchCalendar,
            onPressed: () => setState(() => calendar = !calendar),
          ),
      ],
      filters: [
        if (inWindow || widget.chatJid == null)
          searchFilterChip(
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
            onDeleted: chatKey == null
                ? null
                : () => setState(() {
                    _chatKey = null;
                    calendar = false;
                  }),
          ),
        if (inWindow && (chatKey == null || _accountId != null))
          ?searchAccountFilter(
            ref,
            _accountId,
            (id) => setState(() => _accountId = id),
          ),
        searchFilterChip(
          sender.isEmpty ? l10n.filterSender : sender,
          onDeleted: sender.isEmpty ? null : () => setState(() => sender = ''),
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
        searchFilterChip(
          dates == null
              ? l10n.filterDate
              : '${datesLabel(dates!.start)} – ${datesLabel(dates!.end)}',
          onDeleted: dates == null ? null : () => setState(() => dates = null),
          onPressed: () async {
            final value = await showDateRangePicker(
              context: context,
              initialDateRange: dates,
              firstDate: DateTime(1970),
              lastDate: DateTime.now(),
            );
            if (value != null && mounted) setState(() => dates = value);
          },
        ),
        searchTypeFilter(
          value: type,
          labels: labels,
          hint: type == HistoryType.any ? l10n.filterType : null,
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
                  await appPrefs.enableSearches(v);
                  await _history();
                },
              ),
              if (recent.isNotEmpty)
                ListTile(
                  title: Text(l10n.recentQueries),
                  trailing: TextButton(
                    onPressed: () async {
                      await appPrefs.remove('recent_queries');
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
