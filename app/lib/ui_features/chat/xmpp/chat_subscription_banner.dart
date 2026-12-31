// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/pending.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_features/contacts/contacts_viewmodel.dart';
import 'package:resonchat/ui_features/pending/pending_requests_viewmodel.dart';

/// Adding a contact is unilateral. Presence sharing is managed in the profile.
class ChatSubscriptionBanner extends ConsumerWidget {
  const ChatSubscriptionBanner({super.key, required this.chatJid});

  final String chatJid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(contactStateProvider(chatJid)).value;
    if (state == null || state.inRoster) return const SizedBox.shrink();

    final chat = ChatRef.tryParse(chatJid)!;
    final peer = XmppConfig.normalize(chat.conversationId);
    final requests = ref.watch(subscriptionRequestsProvider).value;
    if (requests == null) return const SizedBox.shrink();
    final incoming = requests
        .where(
          (r) =>
              !r.outgoing &&
              r.account.id == chat.accountId &&
              XmppConfig.normalize(r.userId) == peer,
        )
        .firstOrNull;
    return _ContactPrompt(
      key: ValueKey(chat),
      accountId: chat.accountId,
      peer: peer,
      incoming: incoming,
    );
  }
}

class _ContactPrompt extends ConsumerStatefulWidget {
  const _ContactPrompt({
    super.key,
    required this.accountId,
    required this.peer,
    required this.incoming,
  });

  final String accountId;
  final String peer;
  final ContactRequest? incoming;

  @override
  ConsumerState<_ContactPrompt> createState() => _ContactPromptState();
}

enum _Submission { idle, sending, added, accepted }

class _ContactPromptState extends ConsumerState<_ContactPrompt> {
  var _submission = _Submission.idle;

  VoidCallback? _dismissError;

  @override
  void didUpdateWidget(_ContactPrompt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.incoming == null) != (widget.incoming == null)) {
      _dismissError?.call();
    }
  }

  @override
  void dispose() {
    _dismissError?.call();
    super.dispose();
  }

  Future<void> _submit({bool accept = true}) async {
    if (!mounted || _submission != _Submission.idle) return;
    final incoming = widget.incoming;
    if (!accept && incoming == null) return;
    _dismissError?.call();
    _dismissError = null;
    final l10n = context.l10n;
    setState(() => _submission = _Submission.sending);
    String? error;
    try {
      if (incoming != null) {
        await ref
            .read(pendingRequestsViewModelProvider.notifier)
            .answerSubscription(incoming, accept: accept);
      } else {
        final result = await ref
            .read(contactsViewModelProvider.notifier)
            .addContactByJid(widget.peer, accountId: widget.accountId);
        if (result.contactAdded != true) {
          error =
              result.contactAdded == null &&
                  result.chatKey != null &&
                  !result.isRoom
              ? l10n.notConnectedTryAgain
              : l10n.contactAddFailed;
        }
      }
    } catch (_) {
      error = incoming == null ? l10n.contactAddFailed : l10n.operationFailed;
    }
    if (!mounted) return;
    if (error != null) {
      setState(() => _submission = _Submission.idle);
      if ((incoming == null) != (widget.incoming == null)) return;
      _dismissError = AppNotice.of(context)
          .error(error, retry: incoming == null ? _submit : null);
      return;
    }
    setState(
      () => _submission = incoming == null
          ? _Submission.added
          : accept
          ? _Submission.accepted
          : _Submission.idle,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_submission == _Submission.added) return const SizedBox.shrink();
    final accepted = _submission == _Submission.accepted;
    final sending = _submission == _Submission.sending;
    final incoming = widget.incoming != null;
    if (!accepted &&
        !incoming &&
        ref.watch(rosterReadyProvider(widget.accountId)).value != true) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final text = accepted
        ? l10n.subscriptionBannerAccepted
        : incoming
        ? l10n.subscriptionBannerIncoming
        : l10n.subscriptionBannerNone;

    return Material(
      color: scheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(Icons.person_add_outlined, color: scheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
            if (!accepted && incoming)
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: sending ? null : () => _submit(accept: false),
                      child: Text(l10n.decline),
                    ),
                    FilledButton(
                      onPressed: sending ? null : _submit,
                      child: Text(l10n.accept),
                    ),
                  ],
                ),
              )
            else if (!accepted)
              TextButton(
                onPressed: sending ? null : _submit,
                child: Text(l10n.addContact),
              ),
          ],
        ),
      ),
    );
  }
}
