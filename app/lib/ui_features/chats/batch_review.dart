// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/batch_submission.dart';
import 'package:resonchat/domain/messaging/batch_pacer.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/chat/actions/tracking_dialog.dart';
import 'package:resonchat/ui_features/chat/composer/chat_composer.dart';
import 'package:resonchat/ui_features/chat/emoji/emoji_picker_panel.dart';
import 'package:resonchat/ui_features/chat/media/attachment_preview.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';
import 'package:resonchat/ui_features/security/xmpp/track_dialogs.dart';

typedef ForwardToTarget = Future<BatchResult> Function(
  BuildContext context,
  String key,
);

Future<bool> forwardSelection(
  BuildContext context,
  ConversationSelection selection, {
  required String preview,
  required ForwardToTarget forward,
  bool plaintext = false,
}) async {
  final row = selection.single;
  if (row == null) {
    return reviewBatch(
      context,
      selection.multiple,
      title: context.l10n.forward,
      text: preview,
      forward: forward,
      plaintext: plaintext,
    );
  }
  final notices = AppNotice.of(context);
  final l = context.l10n;
  final result = await forward(context, row.ref.key);
  if (result.complete) {
    notices.success(l.forwardedTo(row.chat.conversationName));
  } else if (result.reason != null) {
    notices.error(result.reason!);
  }
  return result.complete;
}

Future<bool> reviewBatch(
  BuildContext context,
  List<SendTarget> targets, {
  required String title,
  String text = '',
  List<PendingAttachment> files = const [],
  bool Function()? active,
  ForwardToTarget? forward,
  bool plaintext = false,
}) async {
  final unique = {for (final target in targets) target.row.ref: target};
  if (unique.isEmpty) return false;
  final entries = unique.values.map(BatchSubmission.new).toList();
  await showAdaptiveForm<void>(
    size: FormSize.large,
    context: context,
    barrierDismissible: false,
    builder: (_) => _BatchReview(
      entries: entries,
      title: title,
      text: text,
      files: files,
      active: () => context.mounted && (active?.call() ?? true),
      forward: forward,
      plaintext: plaintext,
    ),
  );
  return entries.every((e) => e.result.complete);
}

class _BatchReview extends ConsumerStatefulWidget {
  const _BatchReview({
    required this.entries,
    required this.title,
    required this.text,
    required this.files,
    required this.active,
    required this.forward,
    required this.plaintext,
  });
  final List<BatchSubmission> entries;
  final String title, text;
  final List<PendingAttachment> files;
  final bool Function() active;
  final ForwardToTarget? forward;
  final bool plaintext;
  @override
  ConsumerState<_BatchReview> createState() => _BatchReviewState();
}

enum _Step { compose, confirm, results }

class _BatchReviewState extends ConsumerState<_BatchReview> {
  late final _text = ChatComposer()..text = widget.text;
  late final _files = [...widget.files];
  late final _entries = widget.entries;
  late _Step _step = widget.forward == null ? _Step.compose : _Step.confirm;
  List<OutgoingContent> _items = const [];
  bool _busy = false;
  bool _stop = false;
  bool get _active =>
      mounted &&
      !_stop &&
      widget.active() &&
      !AppLock.instance.locked &&
      ModalRoute.of(context)?.isActive == true;
  bool get _empty => _files.isEmpty && _text.text.trim().isEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.forward != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _prepare();
      });
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool _valid(SendTarget target) {
    if (!_active) return false;
    final (:row, :session) = target;
    final inbox = ref.read(chatsProvider);
    if (inbox.isLoading || inbox.hasError) return false;
    final current = ref.read(conversationProvider(row.ref.key));
    return identical(accountHub.session(row.account.id), session) &&
        identical(bindTarget(ref, row)?.session, session) &&
        current != null &&
        !current.archived &&
        current.id == row.chat.id &&
        current.isGroup == row.chat.isGroup &&
        (!row.chat.canEncrypt || current.canEncrypt);
  }

  Future<bool?> _mode(SendTarget target) async {
    if (!_valid(target)) return null;
    final mode = await target.session.conversations.sendsEncrypted(
      target.row.chat.id,
    );
    return mode == null || !_valid(target) ? null : !widget.plaintext && mode;
  }

  Future<void> _attach() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final files = await FilePicker.pickFiles();
      if (!_active) return;
      for (final file in files) {
        _files.add((name: file.name, read: file.readAsBytes));
      }
    } catch (_) {
      if (mounted) AppNotice.of(context).error(context.l10n.shareFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _emoji() async {
    final emoji = await showAdaptiveForm<String>(
      context: context,
      size: FormSize.large,
      builder: (ctx) => SizedBox(
        height: 380,
        child: EmojiPickerPanel(onPick: (value) => Navigator.pop(ctx, value)),
      ),
    );
    if (mounted && emoji != null) setState(() => _text.insert(emoji));
  }

  Future<void> _prepare() async {
    if (_busy) return;
    setState(() => _busy = true);
    final l = context.l10n;
    try {
      final items = <OutgoingContent>[];
      if (widget.forward == null) {
        if (_text.text.trim().isNotEmpty) {
          final text = await prepareBodyForSend(context, _text.text);
          if (!_active || text == null || text.trim().isEmpty) return;
          items.add(TextContent(text));
        }
        for (final file in _files) {
          final bytes = await file.read();
          if (!mounted || !_active) return;
          final cleaned = await prepareMediaForSend(context, bytes);
          if (!_active || cleaned == null) return;
          if (cleaned.isEmpty) throw const FormatException();
          items.add(AttachmentContent(cleaned, fileName: file.name));
        }
        if (items.isEmpty) return;
      }
      for (final entry in _entries) {
        if (!_active) return;
        try {
          entry.encrypted = await _mode(entry.target);
        } catch (_) {
          entry.encrypted = null;
        }
      }
      if (!_active) return;
      _items = items;
      _step = _Step.confirm;
    } catch (_) {
      if (mounted) AppNotice.of(context).error(l.shareFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    if (_busy || !_active) return;
    final retry = _step == _Step.results;
    setState(() {
      _busy = true;
      _step = _Step.results;
    });
    final l = context.l10n;
    final pacer = BatchPacer();
    try {
      for (final entry in _entries) {
        if (retry && entry.result.status != BatchStatus.failed) continue;
        if (!_active) {
          entry.result = const BatchResult(BatchStatus.cancelled);
          continue;
        }
        final target = entry.target;
        final key = target.row.ref.key;
        final forward = widget.forward;
        Future<bool> ready() async =>
            entry.encrypted != null && await _mode(target) == entry.encrypted;
        try {
          if (forward != null) {
            await pacer.beforeNext();
            if (await ready() && mounted) {
              entry.result = await forward(context, key);
            } else {
              entry.result = BatchResult(
                BatchStatus.cancelled,
                l.shareTargetUnavailable,
              );
            }
          } else {
            entry.result = await entry.submit(
              _items,
              pacer: pacer,
              send: (content) async {
                if (!await ready() || !mounted) {
                  return _active
                      ? Rejected(l.shareTargetUnavailable)
                      : const Cancelled();
                }
                return target.session.outbox.submit(
                  target.row.chat.id,
                  content,
                  l,
                  expectedEncryption: entry.encrypted,
                  confirm: sendConfirmation(context, chatJid: key),
                );
              },
            );
          }
        } catch (_) {
          // The outcome of an interrupted forward can be ambiguous.
          entry.result = forward == null
              ? BatchResult(BatchStatus.failed, l.notConnectedTryAgain)
              : BatchResult(BatchStatus.partial, l.batchPartial);
        }
        if (mounted) setState(() {});
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _stop = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the inbox snapshot live between selection, review and each submission.
    ref.watch(chatsProvider.select((state) => state.isLoading));
    final l = context.l10n;
    final compose = _step == _Step.compose;
    final results = _step == _Step.results;
    final empty = compose && _empty;
    final failed = _entries.any((e) => e.result.status == BatchStatus.failed);
    return PopScope(
      canPop: !_busy,
      child: AdaptiveDialog(
        scrollable: false,
        title: Text(switch (_step) {
          _Step.compose => widget.title,
          _Step.confirm => l.batchConfirm,
          _Step.results => l.batchResults,
        }),
        actions: [
          TextButton(
            onPressed: !_busy
                ? () => Navigator.pop(context)
                : results && !_stop
                ? () => setState(() => _stop = true)
                : null,
            child: Text(results && !_busy ? l.done : l.cancel),
          ),
          if (_step == _Step.confirm && widget.forward == null)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _step = _Step.compose;
                      _items = const [];
                    }),
              child: Text(l.edit),
            ),
          if (!results || failed)
            FilledButton(
              onPressed:
                  _busy ||
                      (compose && empty) ||
                      (!compose && _entries.any((e) => e.encrypted == null))
                  ? null
                  : compose
                  ? _prepare
                  : _send,
              child: Text(
                compose
                    ? l.nextAction
                    : results
                    ? l.batchRetry
                    : l.batchSend(_entries.length),
              ),
            ),
        ],
        content: SizedBox(
          width: 440,
          height: 460,
          child: ListView.builder(
            key: ValueKey(_step),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: _entries.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) return _summary(l, empty);
              return _recipient(l, _entries[index - 1]);
            },
          ),
        ),
      ),
    );
  }

  String _status(AppLocalizations l, BatchStatus status) => switch (status) {
    BatchStatus.pending => l.batchPending,
    BatchStatus.submitted => l.batchAccepted,
    BatchStatus.queued => l.batchQueued,
    BatchStatus.failed => l.batchFailed,
    BatchStatus.cancelled => l.batchCancelled,
    BatchStatus.partial => l.batchPartial,
  };

  Widget _summary(AppLocalizations l, bool empty) {
    final compose = _step == _Step.compose;
    final results = _step == _Step.results;
    final groups = _entries.where((e) => e.target.row.chat.isGroup).length;
    final counts = <String, int>{};
    for (final entry in _entries) {
      if (results) {
        final label = _status(l, entry.result.status);
        counts[label] = (counts[label] ?? 0) + 1;
      } else if (!compose && entry.encrypted != null) {
        final label = entry.encrypted! ? l.batchEncrypted : l.batchPlain;
        counts[label] = (counts[label] ?? 0) + 1;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy) const LinearProgressIndicator(),
        Text(l.selectedCount(_entries.length)),
        if (groups > 0) Text(l.batchGroups(groups)),
        if (counts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final count in counts.entries)
                  Text(
                    '${count.key}  ${count.value}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
              ],
            ),
          ),
        if (!results) ...[
          Text(l.shareReviewHint),
          if (_files.isNotEmpty) Text(l.shareFilesHint),
          const SizedBox(height: 12),
          if (compose) ...[
            TextField(
              controller: _text,
              enabled: !_busy,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(hintText: l.batchMessage),
              onChanged: (_) {
                if (empty != _empty) {
                  setState(() {});
                }
              },
            ),
            Row(
              children: [
                IconButton(
                  onPressed: _busy ? null : _emoji,
                  tooltip: l.stickerEmoji,
                  icon: const Icon(Icons.emoji_emotions_outlined),
                ),
                IconButton(
                  onPressed: _busy ? null : _attach,
                  tooltip: l.attachFile,
                  icon: const Icon(Icons.attach_file),
                ),
              ],
            ),
          ] else if (widget.forward != null)
            Text(widget.text)
          else
            for (final item in _items.whereType<TextContent>()) Text(item.text),
          for (final file in _files)
            ListTile(
              title: Text(file.name),
              trailing: compose
                  ? IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: l.clear,
                      onPressed: _busy
                          ? null
                          : () => setState(() => _files.remove(file)),
                    )
                  : null,
            ),
        ],
      ],
    );
  }

  Widget _recipient(AppLocalizations l, BatchSubmission entry) {
    final compose = _step == _Step.compose;
    final results = _step == _Step.results;
    final removable =
        !results &&
        !_busy &&
        _entries.length > 1 &&
        (compose || entry.encrypted == null);
    final row = entry.target.row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConversationChoice(
          key: ValueKey(row.ref),
          row: row,
          onTap: !removable
              ? null
              : () => setState(() => _entries.remove(entry)),
          trailing: removable ? const Icon(Icons.remove_circle_outline) : null,
        ),
        Wrap(
          spacing: 8,
          children: [
            if (row.chat.isGroup) Text(l.batchGroup),
            if (!compose && !results && entry.encrypted != null)
              Text(entry.encrypted! ? l.batchEncrypted : l.batchPlain),
            if (!compose && !results && !_busy && entry.encrypted == null)
              Text(l.shareTargetUnavailable),
            if (results && entry.accepted > 0 && !entry.result.complete)
              Text('${l.batchAccepted} ${entry.accepted}/${_items.length}'),
            if (results)
              Text(entry.result.reason ?? _status(l, entry.result.status)),
          ],
        ),
      ],
    );
  }
}
