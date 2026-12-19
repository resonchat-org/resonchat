// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';

Future<String?> _input(
  BuildContext context,
  String label, {
  String? hint,
  bool secret = false,
}) async {
  String value = '';
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(label),
      content: TextField(
        decoration: InputDecoration(hintText: hint),
        autofocus: true,
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (v) => value = v,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, value.trim()),
          child: Text(ctx.l10n.continueAction),
        ),
      ],
    ),
  );
}

Future<void> createMatrixGroup(
  BuildContext context,
  MatrixSession session,
  void Function(String) open,
) async {
  final name = await _input(context, context.l10n.matrixCreateGroup);
  if (name == null || name.isEmpty) return;
  try {
    final room = await session.client.createGroupChat(
      groupName: name,
      enableEncryption: true,
    );
    if (context.mounted) open(room);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.notConnectedTryAgain)),
      );
    }
  }
}

class MatrixProfile extends StatefulWidget {
  const MatrixProfile(this.session, {super.key, this.roomId, this.openChat});
  final MatrixSession session;
  final String? roomId;
  final void Function(String key)? openChat;
  @override
  State<MatrixProfile> createState() => _MatrixProfileState();
}

class _MatrixProfileState extends State<MatrixProfile> {
  MatrixSession get session => widget.session;
  mx.Client get client => session.client;
  bool busy = false;
  KeyVerification? request;
  late final StreamSubscription<void> sub;
  @override
  void initState() {
    super.initState();
    _observe(session.verification);
    sub = session.roomChanges.listen((_) {
      if (!mounted) return;
      _observe(session.verification);
      setState(() {});
    });
  }

  void _observe(KeyVerification? next) {
    if (identical(request, next)) return;
    request?.onUpdate = null;
    request = next;
    next?.onUpdate = () {
      if (mounted) setState(() {});
    };
  }

  @override
  void dispose() {
    sub.cancel();
    request?.onUpdate = null;
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.matrixActionFailed)));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget action(String label, Future<void> Function() fn) =>
      ListTile(title: Text(label), onTap: busy ? null : () => run(fn));
  Widget prompt(
    String label,
    Future<void> Function(String) fn, {
    String? hint,
    bool secret = false,
  }) => action(label, () async {
    final value = await _input(context, label, hint: hint, secret: secret);
    if (value != null && value.isNotEmpty) await fn(value);
  });
  AppLocalizations get l10n => context.l10n;

  void open(String id) {
    if (!mounted) return;
    Navigator.pop(context);
    widget.openChat?.call(
      ChatRef(accountId: session.account.id, conversationId: id).key,
    );
  }

  @override
  Widget build(BuildContext context) {
    final roomId = widget.roomId;
    final room = roomId == null ? null : client.getRoomById(mx.RoomId(roomId));
    return Scaffold(
      appBar: AppBar(
        title: Text(
          room == null
              ? session.account.label
              : session.rooms.displayName(room),
        ),
      ),
      body: ListView(
        children: [
          if (busy) const LinearProgressIndicator(),
          SelectableText(
            roomId ?? session.account.userId,
            textAlign: TextAlign.center,
          ),
          if (roomId == null) ..._account(),
          if (room != null) ..._room(room),
        ],
      ),
    );
  }

  Iterable<Widget> _account() sync* {
    if (!client.isLogged()) {
      yield Text(l10n.matrixReconnect);
      return;
    }
    yield prompt(l10n.matrixStartChat, (address) async {
      final result = await session.contacts.startChat(address);
      final chat = ChatRef.tryParse(result.chatKey);
      if (chat == null) throw const FormatException();
      open(chat.conversationId);
    }, hint: l10n.matrixAddressHint);
    yield action(
      l10n.matrixCreateGroup,
      () => createMatrixGroup(context, session, open),
    );
    yield const Divider();
    yield ListTile(
      title: Text(l10n.matrixCurrentDevice),
      subtitle: SelectableText(client.deviceID ?? ''),
    );
    yield prompt(
      l10n.matrixRecoverKeys,
      (secret) async {
        final encryption = client.encryption!;
        await encryption.ssss.open().unlock(keyOrPassphrase: secret);
        await encryption.keyManager.loadAllKeys();
        session.refresh();
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(l10n.matrixKeysLoaded)));
        }
      },
      hint: l10n.matrixEnterRecoveryKey,
      secret: true,
    );
    final verification = request;
    if (verification != null) yield* _verification(verification);
    for (final device
        in client.userDeviceKeys[client.userID]?.deviceKeys.values ??
            const <mx.DeviceKeys>[]) {
      final deviceId = device.deviceId;
      if (deviceId == null || deviceId == client.deviceID) continue;
      yield action(l10n.matrixVerifyDevice(deviceId), () async {
        session.verification = await device.startVerification();
        session.refresh();
      });
    }
  }

  Iterable<Widget> _verification(KeyVerification v) sync* {
    yield ListTile(title: Text(v.userId), subtitle: Text(v.deviceId ?? ''));
    switch (v.state) {
      case KeyVerificationState.askAccept:
        yield action(l10n.matrixAcceptVerification, v.acceptVerification);
        yield action(l10n.decline, v.rejectVerification);
      case KeyVerificationState.askChoice:
        yield action(
          l10n.matrixCompareCodes,
          () => v.continueVerification('m.sas.v1'),
        );
      case KeyVerificationState.askSSSS:
        yield prompt(
          l10n.matrixEnterRecoveryKey,
          (key) => v.openSSSS(keyOrPassphrase: key),
          secret: true,
        );
      case KeyVerificationState.askSas:
        final emoji = v.sasTypes.contains('emoji');
        yield ListTile(
          title: Text(
            emoji
                ? v.sasEmojis.map((e) => e.emoji).join(' ')
                : v.sasNumbers.join('  '),
            style: const TextStyle(fontSize: 23),
          ),
          subtitle: Text(l10n.matrixCompareHint),
        );
        yield action(l10n.matrixCodesMatch, v.acceptSas);
        yield action(l10n.matrixCodesDiffer, v.rejectSas);
      case KeyVerificationState.done:
        yield ListTile(title: Text(l10n.matrixVerified));
      case KeyVerificationState.error:
        yield ListTile(title: Text(l10n.matrixVerificationFailed));
      default:
        yield action(l10n.matrixWaiting, () => v.cancel());
    }
  }

  Iterable<Widget> _room(mx.Room room) sync* {
    yield ListTile(
      title: Text(
        room.encrypted ? l10n.matrixEncrypted : l10n.matrixUnencrypted,
      ),
      subtitle: Text(room.topic),
    );
    if (!room.encrypted) {
      yield action(l10n.matrixEnableEncryption, () => room.enableEncryption());
    }
    yield prompt(
      l10n.inviteMember,
      (id) => room.invite(mx.UserId(id)),
      hint: l10n.matrixIdHint,
    );
    yield prompt(l10n.editRoomName, (name) async {
      await room.setName(name);
    });
    yield prompt(l10n.editSubject, (topic) async {
      await room.setDescription(topic);
    });
    yield action(l10n.leaveRoom, () async {
      if (!await confirm(l10n.matrixLeaveConfirm)) return;
      await room.leave();
      if (mounted) Navigator.pop(context, true);
    });
    for (final member in room.getParticipants()) {
      yield ListTile(
        title: Text(member.id),
        trailing: member.id == client.userID
            ? null
            : IconButton(
                icon: const Icon(Icons.person_remove_outlined),
                tooltip: l10n.removeMember,
                onPressed: () => run(() async {
                  if (await confirm(l10n.removeMemberConfirm(member.id))) {
                    await room.kick(member.id);
                  }
                }),
              ),
      );
    }
  }

  Future<bool> confirm(String title) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ctx.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.confirmAction),
            ),
          ],
        ),
      ) ??
      false;
}
