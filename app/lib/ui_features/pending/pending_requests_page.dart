// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pending requests: contact subscriptions and group invitations.
//
// Recorded and answered by the user, not approved on arrival. Approving
// automatically would mean anyone can subscribe or pull you into a room with
// no say in it.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/state/matrix/pending.dart';
import 'package:resonchat/state/pending.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/overlays/text_input_dialog.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/chats/message_preview.dart';
import 'package:resonchat/ui_features/pending/pending_requests_viewmodel.dart';
import 'package:resonchat/ui_features/room/matrix/member_actions.dart';
import 'package:resonchat/ui_features/room/member_list.dart';
import 'package:resonchat/ui_features/security/matrix/verification_page.dart';

// Read only when a new request arrives. Overlapping routes during a
// transition must not re-enable reminders when the older page disposes.
int _openPages = 0;
bool get pendingRequestsOpen => _openPages > 0;

class PendingRequestsPage extends ConsumerStatefulWidget {
  const PendingRequestsPage({super.key});

  @override
  ConsumerState<PendingRequestsPage> createState() =>
      _PendingRequestsPageState();
}

enum _Kind { incoming, outgoing, invitation, message }

typedef _RequestId = (_Kind, String, String);

class _PendingRequestsPageState extends ConsumerState<PendingRequestsPage> {
  @override
  void initState() {
    super.initState();
    _openPages++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppNotice.of(context).dismiss(PendingRequestsPage);
    });
  }

  @override
  void dispose() {
    _openPages--;
    super.dispose();
  }

  // A request can disappear from its stream before the operation completes.
  // Keep progress and navigation on the page, independent of list positions.
  final _busy = <_RequestId>{};
  PendingRequestsViewModel get _model =>
      ref.read(pendingRequestsViewModelProvider.notifier);

  Future<void> _run(_RequestId id, Future<void> Function() action) async {
    if (_busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      await action();
    } catch (error) {
      if (mounted) {
        AppNotice.of(context).error(
          describeRoomError(context.l10n, error, context.l10n.operationFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _accept(GroupInvitation invite) async {
    final l = context.l10n;
    var nick = '';
    if (invite.suggestedNick case final initial?) {
      final chosen = await showTextInputDialog(
        context,
        l.joinRoom,
        initialValue: initial,
        hint: l.yourNicknameInRoom,
        description: l.nicknameHelper,
        submit: l.join,
        validator: (text) =>
            (text ?? '').trim().isEmpty ? l.yourNicknameInRoom : null,
      );
      if (chosen == null || !mounted) return;
      nick = chosen;
    }
    final result = await _model.acceptInvite(invite, nick: nick);
    if (!mounted) return;
    if (result?.chatKey case final key?) {
      openChat(context, key);
      return;
    }
    final message = switch (result) {
      null => l.noAccountReady,
      AcceptInviteResult(:final reason) => describeRoomJoinError(l, reason),
    };
    AppNotice.of(context).error(message);
  }

  Widget _request({
    required _RequestId id,
    required Account account,
    required Widget leading,
    required String title,
    required Widget subtitle,
    required Future<void> Function() decline,
    Future<void> Function()? accept,
    Future<void> Function()? block,
  }) {
    final l = context.l10n;
    final colors = context.appColors;
    final actions = _busy.contains(id)
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (block != null)
                IconButton(
                  tooltip: l.block,
                  icon: const Icon(Icons.block),
                  color: colors.danger,
                  onPressed: () => _run(id, block),
                ),
              if (accept == null)
                TextButton(
                  onPressed: () => _run(id, decline),
                  child: Text(l.cancel),
                )
              else ...[
                IconButton(
                  tooltip: l.decline,
                  icon: const Icon(Icons.close),
                  color: colors.danger,
                  onPressed: () => _run(id, decline),
                ),
                IconButton(
                  tooltip: l.accept,
                  icon: const Icon(Icons.check),
                  color: colors.accent,
                  onPressed: () => _run(id, accept),
                ),
              ],
            ],
          );
    return LayoutBuilder(
      key: ValueKey(id),
      builder: (_, constraints) {
        final compact = constraints.maxWidth < 400;
        return ListTile(
          leading: leading,
          title: Text(title),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              subtitle,
              AccountInlineLabel.forAccount(account),
              if (compact)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: actions,
                ),
            ],
          ),
          trailing: compact ? null : actions,
        );
      },
    );
  }

  Widget _invitation(GroupInvitation invite) {
    final l = context.l10n;
    final subtitle = invite.sender.isEmpty
        ? l.roomInvitationSubtitleUnknown
        : l.roomInvitationSubtitle(invite.sender);
    return _request(
      id: (_Kind.invitation, invite.account.id, invite.roomId),
      leading: CircleAvatar(
        child: Icon(switch (invite.kind) {
          InvitationKind.group => Icons.groups_outlined,
          InvitationKind.direct => Icons.chat_outlined,
          InvitationKind.space => Icons.hub_outlined,
        }),
      ),
      title: invite.displayName ?? invite.roomId,
      account: invite.account,
      subtitle: Text(subtitle),
      decline: () => _model.declineInvite(invite),
      accept: () => _accept(invite),
    );
  }

  Widget _contact(ContactRequest request) {
    final l = context.l10n;
    final outgoing = request.outgoing;
    final subtitle = outgoing
        ? l.contactRequestPending
        : l.incomingRequestSubtitle;
    return _request(
      id: (
        outgoing ? _Kind.outgoing : _Kind.incoming,
        request.account.id,
        request.userId,
      ),
      leading: ContactAvatar(
        accountId: request.account.id,
        jid: request.userId,
        title: request.userId,
      ),
      title: request.userId,
      account: request.account,
      subtitle: Text(subtitle),
      decline: () => outgoing
          ? _model.cancelOutgoing(request)
          : _model.answerSubscription(request, accept: false),
      accept: outgoing
          ? null
          : () => _model.answerSubscription(request, accept: true),
      block: outgoing ? null : () => _model.blockSubscription(request),
    );
  }

  Widget _message(MessageRequest row) {
    final account = row.session.account;
    final jid = row.chat.jid;
    final l = context.l10n;
    return _request(
      account: account,
      id: (_Kind.message, account.id, jid),
      leading: ContactAvatar(accountId: account.id, jid: jid, title: jid),
      title: jid,
      subtitle: StreamBuilder<MessagePreview?>(
        stream: row.session.timeline(jid).watchPreview(),
        builder: (_, snapshot) => Text.rich(
          snapshot.data?.span(l) ?? TextSpan(text: l.messageRequestHint),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      decline: () => _model.answerMessage(row, accept: false),
      accept: () async {
        await _model.answerMessage(row, accept: true);
        if (mounted) {
          openChat(
            context,
            ChatRef(accountId: account.id, conversationId: jid).key,
          );
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = _body();
    if (DesktopWindows.isTaskRoot(context)) return Scaffold(body: body);
    return ExpressiveScaffold(title: context.l10n.pendingRequests, body: body);
  }

  Widget _body() {
    final l10n = context.l10n;
    final retries = <VoidCallback>[];
    var loading = false;
    List<T> watchRows<T>(StreamProvider<List<T>> provider) {
      final source = ref.watch(provider);
      if (source.hasError) retries.add(() => ref.invalidate(provider));
      loading = loading || source.isLoading;
      return source.value ?? const [];
    }

    final rows = watchRows(subscriptionRequestsProvider);
    final roomRows = watchRows(roomInvitationsProvider);
    final checks = watchRows(matrixVerificationsProvider);
    final knocks = watchRows(matrixJoinRequestsProvider);
    final messages = watchRows(messageRequestsProvider);
    final incoming = rows.where((r) => !r.outgoing);
    final outgoing = rows.where((r) => r.outgoing);
    final direct = roomRows.where((r) => r.kind == InvitationKind.direct);
    final groups = roomRows.where((r) => r.kind != InvitationKind.direct);
    if (retries.isEmpty &&
        rows.isEmpty &&
        roomRows.isEmpty &&
        checks.isEmpty &&
        knocks.isEmpty &&
        messages.isEmpty) {
      if (loading) {
        return const Center(child: CircularProgressIndicator());
      }
      return ExpressiveEmptyState(
        icon: Icons.mark_email_unread_outlined,
        title: l10n.noPendingRequests,
      );
    }
    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 28),
      children: [
        if (retries.isNotEmpty)
          TextButton.icon(
            onPressed: () {
              for (final retry in retries) {
                retry();
              }
            },
            icon: const Icon(Icons.refresh),
            label: Text(l10n.retry),
          ),
        if (messages.isNotEmpty || direct.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.messageRequests),
          ExpressiveGroup(
            children: [
              for (final inv in direct) _invitation(inv),
              for (final row in messages) _message(row),
            ],
          ),
        ],
        if (checks.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.matrixVerifications),
          ExpressiveGroup(
            children: [
              for (final check in checks)
                ListTile(
                  leading: const Icon(Icons.verified_user_outlined),
                  title: Text(check.request.userId),
                  subtitle: Text(check.session.account.label),
                  onTap: () => showMatrixVerification(
                    context,
                    check.session,
                    check.request,
                  ),
                ),
            ],
          ),
        ],
        if (knocks.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.joinRequest),
          ExpressiveGroup(
            children: [
              for (final item in knocks)
                Builder(
                  builder: (anchor) => memberMenuTile(
                    ListTile(
                      leading: const Icon(Icons.group_add_outlined),
                      title: Text(
                        item.session.rooms.displayName(item.member.room),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.member.id),
                          if (item.member.content['reason']
                              case final String reason
                              when reason.trim().isNotEmpty)
                            Text(reason),
                          AccountInlineLabel.forAccount(item.session.account),
                        ],
                      ),
                      onTap: () => matrixMemberActions(
                        anchor,
                        item.session,
                        item.member,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (incoming.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.incomingContactRequests),
          ExpressiveGroup(children: [for (final r in incoming) _contact(r)]),
        ],
        if (outgoing.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.outgoingContactRequests),
          ExpressiveGroup(children: [for (final r in outgoing) _contact(r)]),
        ],
        if (groups.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.invitations),
          ExpressiveGroup(
            children: [for (final inv in groups) _invitation(inv)],
          ),
        ],
      ],
    );
  }
}
