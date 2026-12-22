// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Public channel search sheet (Conversations ChannelDiscoveryActivity).

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/roster/channel_discovery.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';
import 'package:resonchat/ui_features/room/xmpp/directory_viewmodel.dart';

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
  bool _ready = false;
  String? _accountId;
  DirectorySearch? _searchKey;

  @override
  void initState() {
    super.initState();
    _accountId = defaultActionAccountId(
      protocol: ProtocolId.xmpp,
      preferred: widget.initialAccountId,
    );
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    final method = await loadChannelDiscoveryMethod();
    if (!mounted) return;
    setState(() {
      _method = method;
      _ready = true;
    });
    _search();
  }

  Future<void> _promptOptIn() async {
    final l10n = context.l10n;
    final ok = await showConfirmationDialog(
      context,
      title: l10n.channelDiscoveryOptInTitle,
      body: l10n.channelDiscoveryOptInMessage,
      actionLabel: l10n.accept,
    );
    if (!mounted) return;
    if (ok) {
      await saveChannelDiscoveryOptIn(true);
      if (mounted) _search();
    }
  }

  void _search() {
    if (!_ready) return;
    final id = _accountId;
    if (id == null) return;
    final key = (accountId: id, method: _method, query: _query.text.trim());
    if (key == _searchKey) ref.invalidate(xmppDirectoryProvider(key));
    setState(() => _searchKey = key);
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
    final nickCtrl = TextEditingController(
      text: session.account.userId.split('@').first,
    );
    final nick = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.joinChannel),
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
            child: Text(l10n.join),
          ),
        ],
      ),
    );
    nickCtrl.dispose();
    if (nick == null || nick.isEmpty || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(l10n.joining)));
    final result = await ref
        .read(roomSetupProvider)
        .join(
          session.account.id,
          channel.address,
          nick,
          title: channel.displayName,
        );
    if (!mounted) return;
    if (result.key case final key?) {
      Navigator.of(context).pop();
      openChat(context, key);
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.error == null
                ? l10n.noAccountReady
                : l10n.joinRoomFailed(result.error.toString()),
          ),
        ),
      );
    }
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
    final key = _searchKey;
    if (key != null) {
      ref.listen(xmppDirectoryProvider(key), (_, next) {
        if (next is AsyncData<List<PublicChannel>?> && next.value == null) {
          unawaited(_promptOptIn());
        }
      });
    }
    final response = key == null ? null : ref.watch(xmppDirectoryProvider(key));
    final loading = response?.isLoading ?? false;
    final results = response?.value ?? const <PublicChannel>[];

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
                        setState(() {
                          _method = m;
                          _searchKey = null;
                        });
                        await saveChannelDiscoveryMethod(m);
                        if (mounted && _method == m) _search();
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
                    setState(() {
                      _accountId = id;
                      _searchKey = null;
                    });
                    _search();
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
                        _search();
                      },
                    ),
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              if (loading) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: !_ready
                    ? const Center(child: CircularProgressIndicator())
                    : results.isEmpty && !loading
                    ? Center(
                        child: Text(
                          l10n.noChannelsFound,
                          style: TextStyle(color: tg.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        itemCount: results.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 0.5,
                          color: tg.separator,
                          indent: 72,
                        ),
                        itemBuilder: (context, i) {
                          final room = results[i];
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
