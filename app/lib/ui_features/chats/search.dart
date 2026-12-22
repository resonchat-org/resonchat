// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Search UI: the results list, the empty states, and jumping to a hit.
//
// One thing this file is careful about: the same text is used for a *search*
// box and an *open chat by JID* box, and they are not the same action. Opening
// a chat the user typed a fragment of is how a search becomes "it opened a
// conversation I did not ask for", so a query with a space in it is treated as
// a search and never as a JID.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/persistence/recent_searches.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/history_calendar.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';

/// One hit in a search result list.
class SearchHit {
  const SearchHit({
    required this.chatKey,
    required this.chatTitle,
    required this.body,
    required this.time,
    required this.incoming,
    required this.messageAnchor,
  });

  factory SearchHit.fromMatch(MessageMatch m, Map<String, String> titles) =>
      SearchHit(
        chatKey: m.ref.key,
        chatTitle: titles[m.ref.key] ?? m.ref.conversationId,
        body: m.body,
        time: m.timestamp.toLocal(),
        incoming: m.incoming,
        messageAnchor: m.anchor,
      );
  final String chatKey;
  final String chatTitle;
  final String body;
  final DateTime time;
  final bool incoming;

  /// Stable id for scrolling to this message in [ChatPage] ([unreadAnchorOf]).
  final String messageAnchor;
}

/// The list of results, with the empty states that make it usable.
///
/// Three distinct states, not one "nothing found": a search that has not been
/// typed, a search that found nothing, and a search that is running. Collapsing
/// them leaves the user unsure whether the app is broken or the query was bad.
class SearchResults extends StatelessWidget {
  const SearchResults({
    super.key,
    required this.hits,
    required this.running,
    required this.onOpen,
  });

  final List<SearchHit> hits;
  final bool running;
  final void Function(SearchHit hit) onOpen;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    if (hits.isEmpty) {
      return Center(
        child: Text(
          running ? l10n.searching : l10n.noMessagesFound,
          style: TextStyle(color: tg.textSecondary),
        ),
      );
    }
    return ListView.separated(
      itemCount: hits.length,
      separatorBuilder: (_, _) => Divider(height: 0.5, color: tg.separator),
      itemBuilder: (context, i) {
        final hit = hits[i];
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: tg.accent.withValues(alpha: 0.18),
            child: Text(
              hit.chatTitle.isEmpty
                  ? '?'
                  : hit.chatTitle.characters.first.toUpperCase(),
              style: TextStyle(color: tg.accent),
            ),
          ),
          title: Text(
            hit.body,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: AppDimens.chatSubtitleFontSize),
          ),
          subtitle: Text(
            '${hit.chatTitle} · ${_clock(hit.time)}',
            style: TextStyle(
              fontSize: AppDimens.timeFontSize,
              color: tg.textSecondary,
            ),
          ),
          onTap: () => onOpen(hit),
        );
      },
    );
  }

  static String _clock(DateTime t) {
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}

/// Highlights [needle] inside [text], as a styled span.
TextSpan highlightNeedle(
  String text,
  String needle, {
  required TextStyle base,
  required TextStyle match,
}) {
  final trimmed = needle.trim();
  if (trimmed.isEmpty) return TextSpan(text: text, style: base);
  final lowerText = text.toLowerCase();
  final lowerNeedle = trimmed.toLowerCase();
  final spans = <TextSpan>[];
  var cursor = 0;
  while (true) {
    final at = lowerText.indexOf(lowerNeedle, cursor);
    if (at < 0) break;
    if (at > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, at), style: base));
    }
    spans.add(
      TextSpan(text: text.substring(at, at + lowerNeedle.length), style: match),
    );
    cursor = at + lowerNeedle.length;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: base));
  }
  return TextSpan(children: spans);
}

/// The search page: a field, and the results.
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.chatJid,
    this.accountId,
    this.initial = '',
    this.calendar = false,
    this.onResult,
  });
  final ValueChanged<SearchHit>? onResult;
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
  late String _needle = widget.initial;
  late bool calendar = widget.calendar;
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

  Future<void> _openHit(SearchHit hit) async {
    unawaited(_save());
    if (widget.onResult case final onResult?) {
      onResult(hit);
      return;
    }
    // In-chat search: return the hit so the existing page can scroll to it.
    if (widget.chatJid != null) {
      Navigator.of(context).pop(hit);
      return;
    }
    final key = hit.chatKey;
    openChat(context, key, focusMessageAnchor: hit.messageAnchor);
  }

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final filter = (
      sender: sender,
      start: dates?.start,
      end: dates == null ? null : DateUtils.addDaysToDate(dates!.end, 1),
      type: type,
      calendar: calendar,
    );
    final results = ref.watch(
      historySearchProvider((
        needle: _needle,
        key: widget.chatJid,
        account: widget.accountId,
        filter: filter,
      )),
    );
    final labels = [
      l10n.filterAny,
      l10n.text,
      l10n.images,
      l10n.audio,
      l10n.videos,
      l10n.files,
      l10n.links,
    ];
    final datesLabel = MaterialLocalizations.of(context).formatCompactDate;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.onResult == null,
        title: TextField(
          controller: _query,
          autofocus: !widget.calendar,
          textInputAction: TextInputAction.search,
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
          decoration: InputDecoration(
            hintText: widget.chatJid == null
                ? l10n.searchMessages
                : l10n.searchInChat,
            border: InputBorder.none,
            hintStyle: TextStyle(color: tg.textSecondary),
          ),
        ),
        actions: [
          if (widget.chatJid != null)
            IconButton(
              icon: Icon(calendar ? Icons.list : Icons.calendar_month),
              tooltip: l10n.searchCalendar,
              onPressed: () => setState(() => calendar = !calendar),
            ),
          if (_needle.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: l10n.clear,
              onPressed: () {
                _setQuery('');
              },
            ),
        ],
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              spacing: 8,
              children: [
                InputChip(
                  label: Text(sender.isEmpty ? l10n.filterSender : sender),
                  onDeleted: sender.isEmpty
                      ? null
                      : () => setState(() => sender = ''),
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
                InputChip(
                  label: Text(
                    dates == null
                        ? l10n.filterDate
                        : '${datesLabel(dates!.start)} – ${datesLabel(dates!.end)}',
                  ),
                  onDeleted: dates == null
                      ? null
                      : () => setState(() => dates = null),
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
                PopupMenuButton<HistoryType>(
                  initialValue: type,
                  itemBuilder: (_) => [
                    for (final t in HistoryType.values)
                      PopupMenuItem(value: t, child: Text(labels[t.index])),
                  ],
                  onSelected: (t) => setState(() => type = t),
                  child: Chip(
                    label: Text(
                      type == HistoryType.any
                          ? l10n.filterType
                          : labels[type.index],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _needle.isEmpty && filter == noFilter
                ? ListView(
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
                  )
                : results.when(
                    data: (messages) {
                      final titles = _titles(ref);
                      if (calendar) {
                        return HistoryCalendar(
                          messages,
                          (m) => _openHit(SearchHit.fromMatch(m, titles)),
                        );
                      }
                      final hits = [
                        for (final m in messages)
                          SearchHit.fromMatch(m, titles),
                      ];
                      return SearchResults(
                        hits: hits,
                        running: false,
                        onOpen: _openHit,
                      );
                    },
                    loading: () => SearchResults(
                      hits: const [],
                      running: true,
                      onOpen: (_) {},
                    ),
                    error: (e, _) => Center(
                      child: Text(
                        l10n.searchFailed('$e'),
                        style: TextStyle(color: tg.danger),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Map<String, String> _titles(WidgetRef ref) {
    final chats = ref.watch(chatsProvider).value;
    if (chats == null) return const {};
    return {for (final c in chats) c.ref.key: c.chat.conversationName};
  }
}
