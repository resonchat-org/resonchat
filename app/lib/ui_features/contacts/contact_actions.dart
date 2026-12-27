// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mobile "New chat" sheet and the shared add-contact / join / scan flows used
// by the Chats and Contacts tabs.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/jid_input.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/matrix_link.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/contacts/contacts_viewmodel.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/qr/qr_scan_page.dart';
import 'package:resonchat/ui_features/qr/qr_scan_result.dart';
import 'package:resonchat/ui_features/room/create_group_sheet.dart';
import 'package:resonchat/ui_features/room/join_room_sheet.dart';
import 'package:resonchat/ui_features/room/matrix/directory_page.dart';
import 'package:resonchat/ui_features/room/xmpp/channel_discovery_page.dart';
import 'package:resonchat/ui_features/room/xmpp/create_channel_sheet.dart';
import 'package:resonchat/ui_features/spaces/matrix/spaces_page.dart';

/// A compact action sheet on phones/tablets with every way to start or join
/// a conversation. Desktop keeps the inline contact shortcuts instead.
Future<void> showNewChatSheet(
  BuildContext context,
  WidgetRef ref, {
  String? accountId,
}) async {
  final l10n = context.l10n;
  final sessions = ref
      .read(accountHubProvider)
      .sessions
      .where((s) => accountId == null || s.account.id == accountId)
      .toList();
  final matrix = sessions.whereType<MatrixSession>().toList();
  final xmpp = sessions.whereType<XmppSession>().toList();
  String labelled(String title, String label, int count) =>
      count <= 1 ? title : '$title · $label';

  final entries =
      <({IconData icon, String title, Future<void> Function() run})>[
        (
          icon: Icons.person_add_outlined,
          title: l10n.addContact,
          run: () => promptAddContact(context, ref, accountId: accountId),
        ),
        if (sessions.isNotEmpty)
          (
            icon: Icons.login,
            title: l10n.joinRoom,
            run: () => showJoinRoomSheet(context, accountId: accountId),
          ),
        if (sessions.isNotEmpty)
          (
            icon: Icons.group_add_outlined,
            title:
                sessions.every((s) => s.account.protocol == ProtocolId.matrix)
                ? l10n.matrixCreateGroup
                : l10n.createPrivateGroup,
            run: () async {
              final room = await showCreatePrivateGroupSheet(
                context,
                accountId: accountId,
              );
              if (context.mounted && room != null) openChat(context, room.key);
            },
          ),
        for (final session in matrix)
          (
            icon: Icons.travel_explore_outlined,
            title: labelled(
              l10n.publicDirectory,
              session.account.label,
              matrix.length,
            ),
            run: () => showMatrixDirectory(context, session),
          ),
        for (final session in matrix)
          (
            icon: Icons.hub_outlined,
            title: labelled(
              l10n.matrixSpaces,
              session.account.label,
              matrix.length,
            ),
            run: () async {
              showMatrixSpaces(context, session);
            },
          ),
        for (final session in xmpp)
          (
            icon: Icons.travel_explore_outlined,
            title: labelled(
              l10n.discoverChannels,
              session.account.label,
              xmpp.length,
            ),
            run: () => showChannelDiscoveryPage(
              context,
              accountId: session.account.id,
            ),
          ),
        for (final session in xmpp)
          (
            icon: Icons.campaign_outlined,
            title: labelled(
              l10n.createPublicChannel,
              session.account.label,
              xmpp.length,
            ),
            run: () => showCreatePublicChannelSheet(
              context,
              accountId: session.account.id,
            ),
          ),
        for (final session in xmpp)
          (
            icon: Icons.note_alt_outlined,
            title: labelled(
              l10n.noteToSelf,
              session.account.label,
              xmpp.length,
            ),
            run: () =>
                openNoteToSelf(context, ref, accountId: session.account.id),
          ),
        if (supportsQrScan)
          (
            icon: Icons.qr_code_scanner,
            title: l10n.scanQrCode,
            run: () => scanContactQr(context, ref, accountId: accountId),
          ),
      ];

  final picked = await showAdaptivePanel<int>(
    context: context,
    title: l10n.newChat,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, entry) in entries.indexed)
          ListTile(
            leading: ExpressiveIconBadge(icon: entry.icon),
            title: Text(entry.title),
            onTap: () => Navigator.pop(ctx, index),
          ),
      ],
    ),
  );
  if (picked == null || !context.mounted) return;
  await entries[picked].run();
}

Future<void> promptAddContact(
  BuildContext context,
  WidgetRef ref, {
  String? accountId,
  String? matrixId,
  VoidCallback? beforeOpen,
}) async {
  final submit = await showAdaptiveForm<_AddContactSubmit>(
    context: context,
    builder: (_) =>
        _AddContactSheet(initialAccountId: accountId, matrixId: matrixId),
  );
  if (submit == null || submit.jid.isEmpty || !context.mounted) return;
  await addContactFromAddress(
    context,
    ref,
    submit.jid,
    accountId: submit.accountId,
    preferredAccountId: accountId,
    beforeOpen: beforeOpen,
  );
}

Future<void> scanContactQr(
  BuildContext context,
  WidgetRef ref, {
  String? accountId,
  VoidCallback? beforeOpen,
}) async {
  final raw = await AppNavigator.of(context).scanQr();
  if (raw == null || raw.isEmpty || !context.mounted) return;
  final link = parseMatrixLink(raw);
  if (link != null && (link.event != null || link.via.isNotEmpty)) {
    await openMatrixLink(context, link);
    return;
  }
  final address = matrixScanAddress(raw);
  if (address != null &&
      accountsReadyForActions(protocol: ProtocolId.matrix).isNotEmpty) {
    if (isMatrixRoomAddress(address)) {
      await showJoinRoomSheet(
        context,
        initialRoomJid: address,
        accountId: accountId,
      );
    } else {
      await promptAddContact(
        context,
        ref,
        accountId: accountId,
        matrixId: address,
        beforeOpen: beforeOpen,
      );
    }
    return;
  }
  await handleQrScanResult(context, raw, accountId: accountId);
}

Future<void> addContactFromAddress(
  BuildContext context,
  WidgetRef ref,
  String raw, {
  String? accountId,
  String? preferredAccountId,
  VoidCallback? beforeOpen,
}) async {
  final effectiveAccount =
      accountId ?? defaultActionAccountId(preferred: preferredAccountId);
  final OpenChatResult result;
  try {
    result = await ref
        .read(contactsViewModelProvider.notifier)
        .addContactByJid(raw, accountId: effectiveAccount);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.contactAddFailed)));
    }
    return;
  }
  if (!context.mounted) return;
  final l10n = context.l10n;
  if (result.invalidAddress) {
    final matrix =
        effectiveAccount != null &&
        accountHub.session(effectiveAccount)?.account.protocol ==
            ProtocolId.matrix;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(matrix ? l10n.matrixInvalidAddress : l10n.invalidJid),
      ),
    );
    return;
  }
  // A channel address is joined, never rostered as a contact.
  if (result.isRoom) {
    beforeOpen?.call();
    final room = result.roomId;
    if (result.chatKey != null) {
      openChat(context, result.chatKey!);
      return;
    }
    if (room != null) {
      await showJoinRoomSheet(
        context,
        initialRoomJid: room,
        accountId: effectiveAccount,
      );
    }
    return;
  }
  if (result.chatKey == null) {
    if (effectiveAccount == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noAccountReady)));
    }
    return;
  }
  beforeOpen?.call();
  final added = result.contactAdded;
  if (added != null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(added ? l10n.contactRequestSent : l10n.contactAddFailed),
      ),
    );
  }
  openChat(context, result.chatKey!);
}

Future<void> openNoteToSelf(
  BuildContext context,
  WidgetRef ref, {
  required String accountId,
}) async {
  final hub = ref.read(accountHubProvider);
  final account = hub.session(accountId)?.account;
  if (account == null) return;
  final l10n = context.l10n;
  final jid = account.userId.split('/').first;
  final db = hub.database(accountId);
  await db.upsertChat(jid, isGroup: false);
  if ((await db.getChat(jid))?.localNickname.isEmpty == true) {
    final nickname = LocalNickname.tryParse(l10n.noteToSelf);
    if (nickname != null) await db.setLocalNickname(jid, nickname);
  }
  if (!context.mounted) return;
  openChat(context, ChatRef(accountId: accountId, conversationId: jid).key);
}

class _AddContactSubmit {
  const _AddContactSubmit({required this.jid, required this.accountId});
  final String jid;
  final String? accountId;
}

class _AddContactSheet extends StatefulWidget {
  const _AddContactSheet({this.initialAccountId, this.matrixId});
  final String? matrixId;

  final String? initialAccountId;

  @override
  State<_AddContactSheet> createState() => _AddContactSheetState();
}

class _AddContactSheetState extends State<_AddContactSheet> {
  final _jid = TextEditingController();
  late String? _accountId;

  @override
  void initState() {
    super.initState();
    _accountId = defaultActionAccountId(
      preferred: widget.initialAccountId,
      protocol: widget.matrixId == null ? null : ProtocolId.matrix,
    );
    _jid.text = widget.matrixId ?? '';
    _jid.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _jid.dispose();
    super.dispose();
  }

  bool get _matrix =>
      _accountId != null &&
      accountHub.session(_accountId!)?.account.protocol == ProtocolId.matrix;
  String? get _address {
    final value = _jid.text.trim();
    if (!_matrix) return completeJidCandidate(value);
    return MatrixConfig.validUserId(value) || isMatrixRoomAddress(value)
        ? value
        : null;
  }

  void _submit() {
    final jid = _address;
    if (jid == null) return;
    if (_accountId == null && accountsReadyForActions().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.noAccountReady)));
      return;
    }
    Navigator.of(context)
        .pop(_AddContactSubmit(jid: jid, accountId: _accountId));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final jid = _address;
    final typed = _jid.text.trim();
    final jidError = typed.isNotEmpty && jid == null
        ? (_matrix ? l10n.matrixInvalidAddress : l10n.invalidJid)
        : null;
    return AdaptiveDialog(
      title: Text(l10n.addContact),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AccountActionPicker(
            accounts: widget.matrixId == null
                ? null
                : accountsReadyForActions(protocol: ProtocolId.matrix),
            selectedId: _accountId,
            onChanged: (id) => setState(() => _accountId = id),
          ),
          TextField(
            controller: _jid,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (jid != null) _submit();
            },
            decoration: InputDecoration(
              labelText: _matrix ? l10n.matrixAddress : l10n.jid,
              hintText: _matrix ? l10n.matrixAddressHint : l10n.jidHint,
              errorText: jidError,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: jid == null ? null : _submit,
            child: Text(l10n.addContact),
          ),
        ],
      ),
    );
  }
}
