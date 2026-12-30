// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/local_cache.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';

class _NoteConflict implements Exception {}

typedef _Target = (AnnotationsManager, String);

final _note = FutureProvider.autoDispose.family<String, _Target>(
  (ref, target) => target.$1.load(JID.fromString(target.$2)),
  // Refresh on login or explicit retry. A timeout should leave the disk copy visible.
  retry: (_, _) => null,
);

final _cachedNote = FutureProvider.autoDispose
    .family<String?, (AppDatabase, String)>(
      (ref, target) => target.$1.cachedContactNote(target.$2),
    );

/// Edits a contact annotation on the signed-in account's server.
class ContactNoteTile extends ConsumerWidget {
  const ContactNoteTile(this.notes, this.peer, {this.db, super.key});
  final AppDatabase? db;
  final AnnotationsManager? notes;
  final String peer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final manager = notes;
    String? cached() {
      final database = db;
      if (database == null || manager?.notes != null) return null;
      return ref.watch(_cachedNote((database, peer))).value;
    }

    Widget tile(Widget subtitle, {Widget? trailing, VoidCallback? onTap}) =>
        ListTile(
          leading: const Icon(Icons.edit_note_outlined),
          title: Text(l.contactNote),
          subtitle: subtitle,
          trailing: trailing,
          onTap: onTap,
        );
    Widget text(String value) => Text(
      value.isEmpty ? l.contactNoteEmpty : value,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );

    if (manager == null) {
      final value = cached();
      return value == null || value.isEmpty
          ? const SizedBox.shrink()
          : tile(text(value));
    }
    final provider = _note((manager, peer));
    final state = ref.watch(provider);
    void refresh() => ref.invalidate(provider);
    return state.when(
      skipLoadingOnRefresh: false,
      loading: () {
        final value = state.value ?? cached();
        return tile(
          value == null ? const LinearProgressIndicator() : text(value),
        );
      },
      error: (_, _) => tile(
        text(state.value ?? cached() ?? l.contactNoteUnavailable),
        trailing: IconButton(
          tooltip: l.retry,
          icon: const Icon(Icons.refresh),
          onPressed: refresh,
        ),
        onTap: refresh,
      ),
      data: (value) => tile(
        text(value),
        trailing: const Icon(Icons.edit_outlined),
        onTap: () async {
          await showAdaptiveForm<void>(
            context: context,
            builder: (_) => _Editor(manager, peer, value),
          );
          if (context.mounted) refresh();
        },
      ),
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor(this.notes, this.peer, this.original);
  final AnnotationsManager notes;
  final String peer;
  final String original;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _controller = TextEditingController(text: widget.original);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final raw = _controller.text;
      final next = raw.trim().isEmpty ? '' : raw;
      final original = widget.original;
      await widget.notes.update(JID.fromString(widget.peer), (current) {
        if (current != original && current != next) throw _NoteConflict();
        return next;
      });
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is _NoteConflict
            ? context.l10n.contactNoteChanged
            : context.l10n.contactNoteSaveFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AdaptiveDialog(
      title: Text(l.contactNote),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.peer),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            enabled: !_saving,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              hintText: l.contactNoteEmpty,
              errorText: _error,
              errorMaxLines: 4,
            ),
          ),
          const SizedBox(height: 8),
          Text(l.contactNoteHint, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : _controller.clear,
          child: Text(l.clear),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        TextButton(onPressed: _saving ? null : _save, child: Text(l.save)),
      ],
    );
  }
}
