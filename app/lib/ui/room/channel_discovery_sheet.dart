// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Public channel search sheet (Conversations ChannelDiscoveryActivity).

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/roster/channel_discovery.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/accounts/account_action_picker.dart';
import 'package:resonchat/ui/home/open_chat.dart';
import 'package:resonchat/ui/theme.dart';

/// Search and join public MUCs via jabber.network or local disco.
Future<void> showChannelDiscoverySheet(
  BuildContext context, {
  String? accountId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => ChannelDiscoverySheet(initialAccountId: accountId),
  );
}

class ChannelDiscoverySheet extends ConsumerStatefulWidget {
  const ChannelDiscoverySheet({super.key, this.initialAccountId});

  final String? initialAccountId;

  @override
  ConsumerState<ChannelDiscoverySheet> createState() =>
      _ChannelDiscoverySheetState();
}

class _ChannelDiscoverySheetState extends ConsumerState<ChannelDiscoverySheet> {
  final _query = TextEditingController();
  ChannelDiscoveryMethod _method = ChannelDiscoveryMethod.jabberNetwork;
  bool _optedIn = false;
  bool _ready = false;
  bool _loading = false;
  List<PublicChannel> _results = const [];
  String? _accountId;
  ChannelDiscoveryService? _service;

  ChannelDiscoveryService get _discovery {
    final existing = _service;
    if (existing != null) return existing;
    final session = _accountId == null
        ? accountHub.firstXmppSession
        : accountHub.xmppSession(_accountId!);
    final created = ChannelDiscoveryService(
      xmpp: session?.xmpp ?? ref.read(xmppServiceProvider),
    );
    _service = created;
    return created;
  }

  @override
  void initState() {
    super.initState();
    _accountId = defaultActionAccountId(
      protocol: ProtocolId.xmpp,
      preferred: widget.initialAccountId,
    );
    unawaited(_bootstrap());
  }

  void _bindServiceToAccount() {
    final session = _accountId == null
        ? null
        : accountHub.xmppSession(_accountId!);
    if (session == null) return;
    _service = ChannelDiscoveryService(xmpp: session.xmpp);
  }

  Future<void> _bootstrap() async {
    final method = await loadChannelDiscoveryMethod();
    final optedIn = await loadChannelDiscoveryOptIn();
    if (!mounted) return;
    setState(() {
      _method = method;
      _optedIn = optedIn;
      _ready = true;
    });
    if (_method == ChannelDiscoveryMethod.localServer || _optedIn) {
      await _search();
    } else {
      await _promptOptIn();
    }
  }

  Future<void> _promptOptIn() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.channelDiscoveryOptInTitle),
        content: Text(l10n.channelDiscoveryOptInMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.accept),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      await saveChannelDiscoveryOptIn(true);
      setState(() => _optedIn = true);
      await _search();
    }
  }

  Future<void> _search() async {
    if (_method == ChannelDiscoveryMethod.jabberNetwork && !_optedIn) {
      await _promptOptIn();
      return;
    }
    setState(() => _loading = true);
    final results = await _discovery.discover(_query.text, method: _method);
    if (!mounted) return;
    setState(() {
      _results = results;
      _loading = false;
    });
  }

  Future<void> _join(PublicChannel channel) async {
    final l10n = context.l10n;
    final session = _accountId == null
        ? null
        : accountHub.xmppSession(_accountId!);
    if (session == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noAccountReady)));
      return;
    }
    final xmpp = session.xmpp;
    final nickCtrl = TextEditingController(
      text: session.account.userId.split('@').first,
    );
    final nick = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.joinGroup),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              channel.displayName,
              style: Theme.of(ctx).textTheme.titleSmall,
            ),
            Text(
              channel.address,
              style: TextStyle(
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nickCtrl,
              autofocus: true,
              decoration: InputDecoration(labelText: l10n.yourNicknameInRoom),
              onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(nickCtrl.text.trim()),
            child: Text(l10n.joinGroup),
          ),
        ],
      ),
    );
    nickCtrl.dispose();
    if (nick == null || nick.isEmpty || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(l10n.joining)));
    final failure = await xmpp.joinGroupChat(channel.address, nick);
    if (!mounted) return;
    if (failure != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.couldNotJoin('$failure'))),
      );
      return;
    }
    final db = session.db;
    final features = await xmpp.queryRoomFeatures(channel.address);
    final encryptable = isPrivateAndNonAnonymous(features);
    await xmpp.refreshRoomMembership(
      channel.address,
      privateNonAnonymous: encryptable,
      nonAnonymous: isNonAnonymousRoom(features),
    );
    await db.upsertChat(
      channel.address,
      isGroup: true,
      mucNick: nick,
      title: channel.displayName,
      mucPrivateNonAnonymous: encryptable,
    );
    await xmpp.removeFromRosterIfPresent(channel.address);
    unawaited(
      xmpp.publishConferenceBookmark(
        roomJid: channel.address,
        name: channel.displayName,
        nick: nick,
      ),
    );
    if (!mounted) return;
    Navigator.of(context).pop();
    openChat(
      context,
      ChatRef(
        accountId: session.account.id,
        conversationId: channel.address,
      ).key,
    );
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.discoverChannels,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    PopupMenuButton<ChannelDiscoveryMethod>(
                      tooltip: l10n.channelDiscoveryMethod,
                      onSelected: (m) async {
                        await saveChannelDiscoveryMethod(m);
                        _discovery.clearCache();
                        setState(() => _method = m);
                        await _search();
                      },
                      itemBuilder: (ctx) => [
                        CheckedPopupMenuItem(
                          value: ChannelDiscoveryMethod.jabberNetwork,
                          checked:
                              _method == ChannelDiscoveryMethod.jabberNetwork,
                          child: Text(l10n.channelDiscoveryJabberNetwork),
                        ),
                        CheckedPopupMenuItem(
                          value: ChannelDiscoveryMethod.localServer,
                          checked:
                              _method == ChannelDiscoveryMethod.localServer,
                          child: Text(l10n.channelDiscoveryLocalServer),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: AccountActionPicker(
                  accounts: accountsReadyForActions(protocol: ProtocolId.xmpp),
                  selectedId: _accountId,
                  onChanged: (id) {
                    setState(() => _accountId = id);
                    _bindServiceToAccount();
                    _discovery.clearCache();
                    unawaited(_search());
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: TextField(
                  controller: _query,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: l10n.searchChannels,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _query.clear();
                        unawaited(_search());
                      },
                    ),
                  ),
                  onSubmitted: (_) => unawaited(_search()),
                ),
              ),
              if (_loading) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: !_ready
                    ? const Center(child: CircularProgressIndicator())
                    : _results.isEmpty && !_loading
                    ? Center(
                        child: Text(
                          l10n.noChannelsFound,
                          style: TextStyle(color: tg.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _results.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 0.5,
                          color: tg.separator,
                          indent: 72,
                        ),
                        itemBuilder: (context, i) {
                          final room = _results[i];
                          final lang = room.language?.trim();
                          final langOk = lang != null && lang.length == 2;
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundColor: tg.accent.withValues(
                                alpha: 0.15,
                              ),
                              child: Icon(
                                Icons.forum_outlined,
                                color: tg.accent,
                              ),
                            ),
                            title: Text(room.displayName),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  room.address,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (room.description.isNotEmpty)
                                  Text(
                                    room.description,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: tg.textSecondary,
                                      fontSize: 13,
                                    ),
                                  ),
                              ],
                            ),
                            isThreeLine: room.description.isNotEmpty,
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                if (room.numberOfUsers > 0)
                                  Text(
                                    '${room.numberOfUsers}',
                                    style: TextStyle(
                                      color: tg.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                if (langOk)
                                  Text(
                                    lang.toUpperCase(),
                                    style: TextStyle(
                                      color: tg.accent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              ],
                            ),
                            onTap: () => unawaited(_join(room)),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
