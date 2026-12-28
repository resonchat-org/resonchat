// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Per-account block list.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/contacts/ban_list_tile.dart';
import 'package:resonchat/ui_features/contacts/matrix/block_dialog.dart';
import 'package:resonchat/ui_features/contacts/xmpp/ban_list.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/profile/matrix/profile_actions.dart';

class BlockedContactsTile extends StatelessWidget {
  const BlockedContactsTile({
    super.key,
    required this.accountId,
    required this.enabled,
  });
  final String accountId;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ExpressiveTile(
    icon: Icons.block_outlined,
    title: context.l10n.blockedContacts,
    subtitle: context.l10n.blockedContactsSummary,
    onTap: enabled
        ? () => AppNavigator.of(context).openTaskForResult<void>(
            DesktopTask.blocked,
            (_) => BlockedContactsPage(accountId: accountId),
          )
        : null,
  );
}

class BlockedContactsPage extends ConsumerWidget {
  const BlockedContactsPage({super.key, required this.accountId});
  final String accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(accountSessionProvider(accountId));
    if (session is MatrixSession) {
      return _MatrixBlocked(session, key: ObjectKey(session));
    }
    if (session is XmppSession) {
      return _XmppBlocked(session, key: ObjectKey(session));
    }
    return ExpressiveScaffold(
      title: context.l10n.blockedContacts,
      body: Center(child: Text(context.l10n.notConnectedTryAgain)),
    );
  }
}

class _MatrixBlocked extends ConsumerStatefulWidget {
  const _MatrixBlocked(this.session, {super.key});
  final MatrixSession session;
  @override
  ConsumerState<_MatrixBlocked> createState() => _MatrixBlockedState();
}

class _MatrixBlockedState extends ConsumerState<_MatrixBlocked>
    with MatrixProfileActions<_MatrixBlocked> {
  @override
  MatrixSession get session => widget.session;

  Future<void> _add() async {
    final id = await showTextInputDialog(
      context,
      l10n.addBlockedContact,
      hint: l10n.matrixIdHint,
      submit: l10n.block,
      validator: (text) {
        final value = text?.trim() ?? '';
        return MatrixConfig.validUserId(value) &&
                value != session.account.userId
            ? null
            : l10n.matrixInvalidAddress;
      },
    );
    if (mounted && id != null && !session.blocks.contains(id)) {
      await run(() => changeMatrixBlock(context, session, id));
    }
  }

  @override
  Widget build(BuildContext context) => ExpressiveScaffold(
    title: l10n.blockedContacts,
    actions: [
      IconButton(
        tooltip: l10n.addBlockedContact,
        onPressed: busy ? null : _add,
        icon: const Icon(Icons.person_add_disabled_outlined),
      ),
    ],
    body: _blockedList(
      context,
      session.account.userId,
      session.blocks.users,
      busy ? null : (id) => run(() => changeMatrixBlock(context, session, id)),
    ),
  );
}

Widget _blockedList(
  BuildContext context,
  String account,
  Iterable<String> blocked,
  ValueChanged<String>? remove,
) {
  final list = blocked.toList()..sort();
  final l = context.l10n;
  if (list.isEmpty) {
    return ExpressiveEmptyState(
      icon: Icons.block_outlined,
      title: l.blockedContactsEmpty,
    );
  }
  return ListView.builder(
    padding: const EdgeInsets.only(top: 6, bottom: 96),
    itemCount: list.length + 1,
    itemBuilder: (context, index) {
      if (index == 0) return ExpressiveSectionLabel(account);
      final id = list[index - 1];
      return BanListTile(
        address: id,
        removeTooltip: l.unblockContact(id),
        onRemove: remove == null ? null : () => remove(id),
      );
    },
  );
}

class _XmppBlocked extends ConsumerStatefulWidget {
  const _XmppBlocked(this.session, {super.key});
  final XmppSession session;

  @override
  ConsumerState<_XmppBlocked> createState() => _XmppBlockedState();
}

class _XmppBlockedState extends ConsumerState<_XmppBlocked> {
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_syncFromServer());
    });
  }

  Future<void> _syncFromServer() async {
    final s = widget.session;
    setState(() => _syncing = true);
    try {
      await mergeServerBlocklist(s.xmpp, s.db);
      await s.refreshBlockedContacts();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _add() async {
    final l10n = context.l10n;
    final s = widget.session;
    final result = await showAddBanJidDialog(
      context,
      title: l10n.addBlockedContact,
      confirmLabel: l10n.block,
    );
    if (result == null || !mounted) return;
    await blockContact(s.xmpp, s.db, result.jid);
    await s.refreshBlockedContacts();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.contactBlocked)));
    }
  }

  Future<void> _remove(String jid) async {
    final l10n = context.l10n;
    final s = widget.session;
    await unblockContact(s.xmpp, s.db, jid);
    await s.refreshBlockedContacts();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.contactUnblocked)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final account = widget.session.account;
    final async = ref.watch(blockedJidsProvider(account.id));

    return ExpressiveScaffold(
      title: l10n.blockedContacts,
      actions: [
        IconButton(
          tooltip: l10n.addBlockedContact,
          onPressed: () => unawaited(_add()),
          icon: const Icon(Icons.person_add_disabled_outlined),
        ),
        if (_syncing)
          const Padding(
            padding: EdgeInsets.all(16),
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else
          IconButton(
            tooltip: l10n.refresh,
            onPressed: () => unawaited(_syncFromServer()),
            icon: const Icon(Icons.refresh),
          ),
      ],
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (set) => _blockedList(context, account.userId, set, _remove),
      ),
    );
  }
}
