// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:cross_file/cross_file.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/navigation/shared_draft.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';

/// This is a checklist of chats to open, not a batch send. Only the foreground
/// composer can approve files, resolve trust and submit a message.
class XmppShareReview extends ConsumerStatefulWidget {
  const XmppShareReview({
    super.key,
    required this.targets,
    required this.text,
    required this.files,
    required this.canOpen,
  });

  final List<XmppShareTarget> targets;
  final String text;
  final List<XFile> files;
  final bool Function() canOpen;

  @override
  ConsumerState<XmppShareReview> createState() => _XmppShareReviewState();
}

class _XmppShareReviewState extends ConsumerState<XmppShareReview> {
  late final _remaining = [...widget.targets];
  late final _text = TextEditingController(text: widget.text);
  late bool _empty = widget.files.isEmpty && widget.text.trim().isEmpty;
  SharedDraft? _opening;

  void _discardPending() {
    if (_opening != null && identical(sharedDraft.value, _opening)) {
      sharedDraft.value = null;
    }
    _opening = null;
  }

  @override
  void dispose() {
    _discardPending();
    _text.dispose();
    super.dispose();
  }

  Future<void> _open(XmppShareTarget target) async {
    if (_opening != null || _empty || !widget.canOpen()) return;
    final l = context.l10n;
    if (sharedDraft.value != null) {
      AppNotice.of(context).error(l.composerAlreadyInUse);
      return;
    }
    final row = target.row;
    final chat = row.ref;
    // Match the hub openChat will use, even if the whole account runtime
    // was replaced while this sheet retained its original provider scope.
    final hub = accountHub;
    final owner = hub.session(chat.accountId);
    final current = ref.read(conversationProvider(chat.key));
    if (owner == null ||
        !identical(owner, target.session) ||
        !owner.account.enabled ||
        owner.account.protocol != ProtocolId.xmpp ||
        owner.account.id != row.account.id ||
        owner.account.userId != row.account.userId ||
        current == null ||
        current.archived ||
        current.id != row.chat.id ||
        current.isGroup != row.chat.isGroup ||
        (row.chat.canEncrypt && !current.canEncrypt)) {
      AppNotice.of(context).error(l.shareTargetUnavailable);
      return;
    }
    final closed = openChat(context, chat.key);
    if (closed == null) {
      AppNotice.of(context).error(l.shareTargetUnavailable);
      return;
    }
    final draft = _opening = SharedDraft(
      key: chat.key,
      text: _text.text,
      files: widget.files,
      source: SharedDraftSource.xmppShare,
    );
    try {
      queueSharedDraft(
        draft,
        invalidateOn: hub.sessionChanges.where(
          (_) => !identical(hub.session(chat.accountId), owner),
        ),
      );
      await closed;
    } finally {
      // Back before draft restore must not leave a prefill for a later visit.
      _discardPending();
    }
    if (!mounted) return;
    // Opening a chat says nothing about whether the user actually sent.
    setState(() => _remaining.remove(target));
    if (_remaining.isEmpty && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final files = widget.files;
    // The picker stops watching the inbox when it shows this review. Keep its
    // stream live so a tap never reads the last snapshot from selection time.
    final (loading, failed) = ref.watch(
      chatsProvider.select((inbox) => (inbox.isLoading, inbox.hasError)),
    );
    return AdaptiveDialog(
      scrollable: false,
      title: Text(l.shareTarget),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            _remaining.length == widget.targets.length ? l.cancel : l.done,
          ),
        ),
      ],
      content: SizedBox(
        width: 440,
        height: 440,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.shareReviewHint),
                  if (files.isNotEmpty) Text(l.shareFilesHint),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _text,
                    maxLines: 4,
                    minLines: 1,
                    decoration: InputDecoration(
                      labelText: files.isEmpty
                          ? l.messageComposerHint
                          : l.shareCaption,
                    ),
                    onChanged: (value) {
                      final empty = files.isEmpty && value.trim().isEmpty;
                      if (_empty != empty) setState(() => _empty = empty);
                    },
                  ),
                  const SizedBox(height: 8),
                  for (final file in files) Text(file.name),
                  if (loading)
                    const LinearProgressIndicator()
                  else if (failed)
                    TextButton(
                      onPressed: () => ref.invalidate(chatsProvider),
                      child: Text(l.retry),
                    ),
                ],
              ),
            ),
            SliverList.builder(
              itemCount: _remaining.length,
              itemBuilder: (_, index) {
                final target = _remaining[index];
                return ConversationChoice(
                  key: ValueKey(target.row.ref),
                  row: target.row,
                  onTap: _empty || loading || failed
                      ? null
                      : () => _open(target),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
