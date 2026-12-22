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

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/contacts.dart';
import 'package:resonchat/state/matrix/pending.dart';
import 'package:resonchat/state/pending.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/pending/pending_requests_viewmodel.dart';
import 'package:resonchat/ui_features/room/matrix/member_actions.dart';
import 'package:resonchat/ui_features/security/matrix/verification_page.dart';

/// True while [PendingRequestsPage] is on screen.
///
/// A [ValueNotifier] rather than a provider: leaving the page updates this
/// during [State.dispose], and a provider notification at that moment marks
/// the shell dirty while the tree is locked.
final pendingRequestsOpen = ValueNotifier<bool>(false);

class PendingRequestsPage extends ConsumerStatefulWidget {
  const PendingRequestsPage({super.key});

  @override
  ConsumerState<PendingRequestsPage> createState() =>
      _PendingRequestsPageState();
}

class _PendingRequestsPageState extends ConsumerState<PendingRequestsPage> {
  @override
  void initState() {
    super.initState();
    pendingRequestsOpen.value = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    });
  }

  @override
  void dispose() {
    pendingRequestsOpen.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final requests = ref.watch(subscriptionRequestsProvider);
    final invites = ref.watch(roomInvitationsProvider);

    final body = requests.when(
      data: (rows) {
        return invites.when(
          data: (roomRows) => _body(context, ref, tg, l10n, rows, roomRows),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
    );
    if (DesktopWindows.containsTask(context)) {
      return Scaffold(body: body);
    }
    return ExpressiveScaffold(title: l10n.pendingRequests, body: body);
  }

  static Widget _body(
    BuildContext context,
    WidgetRef ref,
    AppColors tg,
    AppLocalizations l10n,
    List<ContactRequest> rows,
    List<GroupInvitation> roomRows,
  ) {
    final incoming = rows.where((r) => !r.outgoing).toList(growable: false);
    final outgoing = rows.where((r) => r.outgoing).toList(growable: false);
    final checks =
        ref.watch(matrixVerificationsProvider).asData?.value ??
        const <MatrixVerification>[];
    final knocks =
        ref.watch(matrixJoinRequestsProvider).asData?.value ??
        const <MatrixJoinRequest>[];
    final messages =
        ref.watch(messageRequestsProvider).asData?.value ??
        const <MessageRequest>[];
    final direct = roomRows.where((r) => r.kind == InvitationKind.direct);
    final groups = roomRows.where((r) => r.kind != InvitationKind.direct);
    if (messages.isEmpty &&
        rows.isEmpty &&
        roomRows.isEmpty &&
        checks.isEmpty &&
        knocks.isEmpty) {
      return ExpressiveEmptyState(
        icon: Icons.mark_email_unread_outlined,
        title: l10n.noPendingRequests,
      );
    }
    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 28),
      children: [
        if (messages.isNotEmpty || direct.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.messageRequests),
          for (final inv in direct) _RoomInviteRow(invite: inv),
          for (final row in messages)
            ListTile(
              title: Text(row.chat.jid),
              subtitle: StreamBuilder<String?>(
                stream: row.session.db.watchLastMessage(row.chat.jid),
                builder: (_, snapshot) => Text(
                  '${row.session.account.label} · ${snapshot.data ?? l10n.messageRequestHint}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: l10n.decline,
                    icon: const Icon(Icons.close),
                    onPressed: () async {
                      final paths = await row.session.db.resolveMessageRequest(
                        row.chat.jid,
                        accept: false,
                      );
                      await mediaStore.deletePaths(paths);
                    },
                  ),
                  IconButton(
                    tooltip: l10n.accept,
                    icon: const Icon(Icons.check),
                    onPressed: () async {
                      await row.session.db.resolveMessageRequest(
                        row.chat.jid,
                        accept: true,
                      );
                      if (context.mounted) {
                        openChat(
                          context,
                          ChatRef(
                            accountId: row.session.account.id,
                            conversationId: row.chat.jid,
                          ).key,
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
        ],
        if (checks.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.matrixVerifications),
          for (final check in checks)
            ListTile(
              leading: const Icon(Icons.verified_user_outlined),
              title: Text(check.request.userId),
              subtitle: Text(check.session.account.label),
              onTap: () =>
                  showMatrixVerification(context, check.session, check.request),
            ),
        ],
        if (knocks.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.joinRequest),
          for (final item in knocks)
            ListTile(
              leading: const Icon(Icons.group_add_outlined),
              title: Text(item.member.id),
              subtitle: Text(
                [
                  item.session.rooms.displayName(item.member.room),
                  item.session.account.label,
                  if (item.member.content['reason'] case final String reason)
                    reason,
                ].join(' · '),
              ),
              onTap: () =>
                  matrixMemberActions(context, item.session, item.member),
            ),
        ],
        if (incoming.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.incomingContactRequests),
          ExpressiveEntrance(
            child: ExpressiveGroup(
              dividers: true,
              children: [
                for (final r in incoming) _IncomingContactRow(request: r),
              ],
            ),
          ),
        ],
        if (outgoing.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.outgoingContactRequests),
          ExpressiveGroup(
            dividers: true,
            children: [
              for (final r in outgoing)
                ListTile(
                  leading: ContactAvatar(
                    accountId: r.account.id,
                    jid: r.userId,
                    title: r.userId,
                  ),
                  title: Text(r.userId),
                  subtitle: Text(l10n.contactRequestPending),
                  trailing: TextButton(
                    onPressed: () => ref
                        .read(pendingRequestsViewModelProvider.notifier)
                        .cancelOutgoing(r),
                    child: Text(l10n.cancel),
                  ),
                ),
            ],
          ),
        ],
        if (groups.isNotEmpty) ...[
          ExpressiveSectionLabel(l10n.invitations),
          for (final inv in groups) _RoomInviteRow(invite: inv),
        ],
      ],
    );
  }
}

class _IncomingContactRow extends ConsumerStatefulWidget {
  const _IncomingContactRow({required this.request});

  final ContactRequest request;

  @override
  ConsumerState<_IncomingContactRow> createState() =>
      _IncomingContactRowState();
}

class _IncomingContactRowState extends ConsumerState<_IncomingContactRow> {
  bool _busy = false;

  Future<void> _answer(bool accept) async {
    if (_busy) return;
    setState(() => _busy = true);
    await ref
        .read(pendingRequestsViewModelProvider.notifier)
        .answerSubscription(widget.request, accept: accept);
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _block() async {
    if (_busy) return;
    setState(() => _busy = true);
    await ref
        .read(pendingRequestsViewModelProvider.notifier)
        .blockSubscription(widget.request);
    if (!mounted) return;
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    return ListTile(
      leading: ContactAvatar(
        accountId: widget.request.account.id,
        jid: widget.request.userId,
        title: widget.request.userId,
      ),
      title: Text(widget.request.userId),
      subtitle: Text(
        l10n.incomingRequestSubtitle,
        style: TextStyle(color: tg.textSecondary, fontSize: 12),
      ),
      trailing: _busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: () => _block(),
                  icon: const Icon(Icons.block),
                  tooltip: l10n.block,
                  color: tg.danger,
                ),
                IconButton(
                  onPressed: () => _answer(false),
                  icon: const Icon(Icons.close),
                  tooltip: l10n.decline,
                  color: tg.danger,
                ),
                IconButton(
                  onPressed: () => _answer(true),
                  icon: const Icon(Icons.check),
                  tooltip: l10n.accept,
                  color: tg.accent,
                ),
              ],
            ),
    );
  }
}

class _RoomInviteRow extends ConsumerStatefulWidget {
  const _RoomInviteRow({required this.invite});

  final GroupInvitation invite;

  @override
  ConsumerState<_RoomInviteRow> createState() => _RoomInviteRowState();
}

class _RoomInviteRowState extends ConsumerState<_RoomInviteRow> {
  bool _busy = false;

  Future<void> _decline() async {
    if (_busy) return;
    setState(() => _busy = true);
    await ref
        .read(pendingRequestsViewModelProvider.notifier)
        .declineInvite(widget.invite);
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _accept() async {
    if (_busy) return;
    final l10n = context.l10n;
    final defaultNick = widget.invite.suggestedNick;
    String nick = '';
    if (defaultNick != null) {
      final nickController = TextEditingController(text: defaultNick);
      final chosen = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.joinRoom),
          content: TextField(
            controller: nickController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: l10n.yourNicknameInRoom,
              helperText: l10n.nicknameHelper,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, nickController.text.trim()),
              child: Text(l10n.join),
            ),
          ],
        ),
      );
      await WidgetsBinding.instance.endOfFrame;
      nickController.dispose();
      if (chosen == null || chosen.isEmpty || !mounted) return;
      nick = chosen;
    }

    setState(() => _busy = true);
    final result = await ref
        .read(pendingRequestsViewModelProvider.notifier)
        .acceptInvite(widget.invite, nick: nick);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result?.chatKey case final key?) {
      openChat(context, key);
      return;
    }
    final message = switch (result) {
      null => l10n.noAccountReady,
      AcceptInviteResult(reason: final reason?) => l10n.joinRoomFailed(reason),
      _ => l10n.matrixJoinFailed,
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final inv = widget.invite;
    final subtitle = inv.sender.isEmpty
        ? l10n.roomInvitationSubtitleUnknown
        : l10n.roomInvitationSubtitle(inv.sender);
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: tg.accent.withValues(alpha: 0.18),
        child: Icon(switch (inv.kind) {
          InvitationKind.group => Icons.groups_outlined,
          InvitationKind.direct => Icons.chat_outlined,
          InvitationKind.space => Icons.hub_outlined,
        }, color: tg.accent),
      ),
      title: Text(inv.displayName ?? inv.roomId),
      subtitle: Text(
        '$subtitle · ${inv.account.label}',
        style: TextStyle(color: tg.textSecondary, fontSize: 12),
      ),
      trailing: _busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: _decline,
                  icon: const Icon(Icons.close),
                  tooltip: l10n.decline,
                  color: tg.danger,
                ),
                IconButton(
                  onPressed: _accept,
                  icon: const Icon(Icons.check),
                  tooltip: l10n.accept,
                  color: tg.accent,
                ),
              ],
            ),
    );
  }
}
