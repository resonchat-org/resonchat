// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/storage_usage.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/overlays/confirmation_dialog.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  return '${value.toStringAsFixed(1)} ${units[index]}';
}

class StoragePage extends ConsumerStatefulWidget {
  const StoragePage({super.key});

  @override
  ConsumerState<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends ConsumerState<StoragePage> {
  Map<Account, AccountStorage>? _usage;
  bool _busy = true;
  String _account = '';
  String _chat = '';
  final _selected = <FileKind>{};
  final _selectedCache = <CacheKind>{};
  final _sizes = <FileKind, int>{};
  final _cacheSizes = <CacheKind, int>{};
  final _chatIds = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final data = await ref.read(accountHubProvider).storageUsage();
      if (!mounted) return;
      _usage = data;
      if (!data.keys.any((a) => a.id == _account)) {
        _account = data.length == 1 ? data.keys.single.id : '';
        _chat = '';
      }
      _summarize();
    } catch (_) {
      _usage = null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Iterable<MapEntry<Account, AccountStorage>> get _scope =>
      _usage!.entries.where((e) => _account.isEmpty || e.key.id == _account);

  void _summarize() {
    _selected.clear();
    _selectedCache.clear();
    _sizes.clear();
    _cacheSizes.clear();
    _chatIds.clear();
    if (_account.isNotEmpty) {
      for (final file in _scope.single.value.files.values) {
        final id = file.references.first.chat;
        if (file.references.every((ref) => ref.chat == id)) _chatIds.add(id);
      }
      if (_chat.isNotEmpty) _chatIds.add(_chat);
    }
    for (final e in _scope) {
      if (_chat.isEmpty) {
        for (final item in e.value.cache.entries) {
          if (item.value <= 0) continue;
          final kind = CacheKind.of(item.key);
          _cacheSizes[kind] = (_cacheSizes[kind] ?? 0) + item.value;
        }
      }
      for (final file in e.value.inChat(_chat.isEmpty ? null : _chat)) {
        final kind = file.value.kind;
        _sizes[kind] = (_sizes[kind] ?? 0) + file.value.bytes;
      }
    }
  }

  Future<void> _clear(String label) async {
    final l = context.l10n;
    final confirmed = await showConfirmationDialog(
      context,
      title: l.storageConfirm(label),
      body: _selected.isEmpty ? l.storageCacheHint : l.storageWarning,
      actionLabel: l.clear,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    setState(() => _busy = true);
    try {
      final selection = <Account, AccountStorage>{};
      for (final e in _scope) {
        final files = Map.fromEntries(
          e.value
              .inChat(_chat.isEmpty ? null : _chat)
              .where((f) => _selected.contains(f.value.kind)),
        );
        final cache = Map.fromEntries(
          e.value.cache.entries.where(
            (item) =>
                item.value > 0 &&
                _selectedCache.contains(CacheKind.of(item.key)),
          ),
        );
        if (cache.isNotEmpty || files.isNotEmpty) {
          selection[e.key] = AccountStorage(cache, files);
        }
      }
      final done = await ref
          .read(accountHubProvider)
          .clearSelectedStorage(selection);
      if (!mounted) return;
      final notice = AppNotice.of(context);
      if (done) {
        notice.info(l.storageCleared);
      } else {
        notice.error(l.storagePartial);
      }
    } catch (_) {
      if (mounted) AppNotice.of(context).error(l.operationFailed);
    }
    if (mounted) await _load();
  }

  Widget _filter(
    IconData icon,
    Map<String, String> options,
    String current,
    ValueChanged<String> change, {
    Map<String, String>? details,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(options[current] ?? current),
      trailing: const Icon(Icons.arrow_drop_down),
      onTap: () async {
        final ids = options.keys.toList();
        final result = await showAdaptivePanel<String>(
          context: context,
          title: options[''],
          scrollable: false,
          builder: (ctx) => ListView.builder(
            itemCount: ids.length,
            itemBuilder: (_, i) {
              final id = ids[i];
              return PickerOption(
                title: Text(options[id]!),
                selected: id == current,
                subtitle: id.isNotEmpty && options[id] != id
                    ? Text(details?[id] ?? id)
                    : null,
                onTap: () => Navigator.pop(ctx, id),
              );
            },
          ),
        );
        if (mounted && result != null && result != current) {
          setState(() {
            change(result);
            _summarize();
          });
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ExpressiveScaffold(
      title: l.storageSpace,
      actions: [
        IconButton(
          tooltip: l.refresh,
          icon: const Icon(Icons.refresh),
          onPressed: _busy ? null : _load,
        ),
      ],
      body: _busy
          ? const Center(child: CircularProgressIndicator())
          : _usage == null
          ? Center(
              child: TextButton(onPressed: _load, child: Text(l.retry)),
            )
          : _content(l),
    );
  }

  Widget _categories<T extends Enum>({
    required String title,
    required String hint,
    required List<T> kinds,
    required String Function(T) label,
    required Map<T, int> sizes,
    required Set<T> selection,
    bool expanded = false,
  }) {
    final all = selection.length == sizes.length;
    return ExpressiveGroup(
      children: [
        ExpansionTile(
          initiallyExpanded: expanded,
          title: Text(title),
          subtitle: Text(hint),
          leading: Checkbox(
            semanticLabel: title,
            tristate: true,
            value: selection.isEmpty
                ? false
                : all
                ? true
                : null,
            onChanged: sizes.isEmpty
                ? null
                : (_) => setState(() {
                    if (all) {
                      selection.clear();
                    } else {
                      selection.addAll(sizes.keys);
                    }
                  }),
          ),
          children: [
            for (final kind in kinds)
              CheckboxListTile(
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: const EdgeInsetsDirectional.only(
                  start: 36,
                  end: 16,
                ),
                title: Text(label(kind)),
                subtitle: Text(_size(sizes[kind] ?? 0)),
                value: selection.contains(kind),
                onChanged: !sizes.containsKey(kind)
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          selection.add(kind);
                        } else {
                          selection.remove(kind);
                        }
                      }),
              ),
          ],
        ),
      ],
    );
  }

  Widget _content(AppLocalizations l) {
    final theme = Theme.of(context);
    final accounts = {
      '': l.storageAllAccounts,
      for (final a in _usage!.keys) a.id: a.label,
    };
    final chats = {'': l.storageAllChats};
    if (_account.isNotEmpty) {
      final names = ref.watch(searchableChatsProvider);
      for (final id in _chatIds) {
        final key = ChatRef(accountId: _account, conversationId: id).key;
        chats[id] = names[key]?.chat.conversationName ?? id;
      }
    }
    final files = _sizes.values.fold(0, (a, b) => a + b);
    final cacheSize = _cacheSizes.values.fold(0, (a, b) => a + b);
    final total = files + cacheSize;
    final selected = _selected.fold(
      _selectedCache.fold<int>(0, (a, k) => a + _cacheSizes[k]!),
      (a, k) => a + _sizes[k]!,
    );
    final label = _size(selected);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        if (accounts.length > 2 || chats.length > 1)
          ExpressiveGroup(
            children: [
              if (accounts.length > 2)
                _filter(Icons.person_outline, accounts, _account, (id) {
                  _account = id;
                  _chat = '';
                }, details: {for (final a in _usage!.keys) a.id: a.userId}),
              if (chats.length > 1)
                _filter(
                  Icons.chat_bubble_outline,
                  chats,
                  _chat,
                  (id) => _chat = id,
                ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_size(total), style: theme.textTheme.headlineMedium),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  minHeight: 10,
                  borderRadius: BorderRadius.circular(8),
                  backgroundColor: total == 0
                      ? theme.colorScheme.surfaceContainerHighest
                      : theme.colorScheme.tertiary,
                  value: total == 0 ? 0 : files / total,
                ),
              ),
            ],
          ),
        ),
        _categories(
          title: '${l.files} · ${_size(files)}',
          hint: l.storageFilesHint,
          expanded: true,
          kinds: FileKind.values,
          sizes: _sizes,
          selection: _selected,
          label: (kind) => switch (kind) {
            FileKind.images => l.images,
            FileKind.videos => l.videos,
            FileKind.audio => l.audio,
            FileKind.documents => l.storageDocuments,
            FileKind.other => l.storageOther,
          },
        ),
        if (_chat.isEmpty)
          _categories(
            title: '${l.storageCache} · ${_size(cacheSize)}',
            hint: l.storageCacheHint,
            kinds: CacheKind.values,
            sizes: _cacheSizes,
            selection: _selectedCache,
            label: (kind) => switch (kind) {
              CacheKind.thumbnails => l.storageThumbnails,
              CacheKind.avatars => l.storageAvatars,
              CacheKind.stickers => l.stickers,
              CacheKind.other => l.storageOther,
            },
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: selected == 0 ? null : () => _clear(label),
            child: Text(l.storageClear(label)),
          ),
        ),
      ],
    );
  }
}
