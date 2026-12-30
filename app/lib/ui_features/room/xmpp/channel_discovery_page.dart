// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Public channel search page (Conversations ChannelDiscoveryActivity).

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/xmpp/roster/channel_discovery.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/overlays/confirmation_dialog.dart';
import 'package:resonchat/ui_core/overlays/text_input_dialog.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/widgets/list_search_field.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';
import 'package:resonchat/ui_features/room/xmpp/directory_viewmodel.dart';

class XmppDirectory extends ConsumerStatefulWidget {
  const XmppDirectory(this.session, {super.key});
  final XmppSession session;
  @override
  ConsumerState<XmppDirectory> createState() => _XmppDirectoryState();
}

class _XmppDirectoryState extends ConsumerState<XmppDirectory> {
  final _query = TextEditingController();
  ChannelDiscoveryMethod _method = ChannelDiscoveryMethod.jabberNetwork;
  bool _ready = false;
  String? _joining;
  DirectorySearch? _searchKey;

  @override
  void initState() {
    super.initState();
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
    final id = widget.session.account.id;
    final key = (accountId: id, method: _method, query: _query.text.trim());
    if (key == _searchKey) ref.invalidate(xmppDirectoryProvider(key));
    setState(() => _searchKey = key);
  }

  Future<void> _join(PublicChannel channel) async {
    final l10n = context.l10n;
    final session = widget.session;
    final nick = await showTextInputDialog(
      context,
      l10n.joinChannel,
      description: channel.displayName == channel.address
          ? channel.address
          : '${channel.displayName}\n${channel.address}',
      hint: l10n.yourNicknameInRoom,
      initialValue: session.account.userId.split('@').first,
      submit: l10n.join,
      validator: (value) =>
          (value ?? '').trim().isEmpty ? l10n.yourNicknameInRoom : null,
    );
    if (nick == null || nick.isEmpty || !mounted) return;

    setState(() => _joining = channel.address);
    final notices = AppNotice.of(context);

    final result = await ref
        .read(roomSetupProvider)
        .join(
          session.account.id,
          channel.address,
          nick,
          title: channel.displayName,
        );
    if (!mounted) return;
    setState(() => _joining = null);
    if (result.key case final key?) {
      DesktopWindows.finish(context, key);
    } else {
      notices.error(
        result.error == null
            ? l10n.noAccountReady
            : describeRoomJoinError(l10n, result.error),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionField<ChannelDiscoveryMethod>(
          title: l10n.channelDiscoveryMethod,
          value: _method,
          options: ChannelDiscoveryMethod.values,
          label: (method) => method == ChannelDiscoveryMethod.jabberNetwork
              ? l10n.channelDiscoveryJabberNetwork
              : l10n.channelDiscoveryLocalServer,
          onChanged: !_ready
              ? null
              : (method) async {
                  setState(() {
                    _method = method;
                    _searchKey = null;
                  });
                  await saveChannelDiscoveryMethod(method);
                  if (mounted && _method == method) _search();
                },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: ListSearchField(
            enabled: _ready && !loading,
            controller: _query,
            hint: l10n.searchChannels,
            onSubmitted: (_) => _search(),
          ),
        ),
        if (loading) const LinearProgressIndicator(),
        Expanded(
          child: !_ready
              ? const Center(child: CircularProgressIndicator())
              : response?.hasError == true && !loading
              ? Center(
                  child: TextButton(
                    onPressed: _search,
                    child: Text(l10n.retry),
                  ),
                )
              : results.isEmpty && !loading
              ? ExpressiveEmptyState(
                  icon: Icons.travel_explore_outlined,
                  title: l10n.noChannelsFound,
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(top: 2, bottom: 24),
                  itemCount: results.length,
                  itemBuilder: (context, i) {
                    final room = results[i];
                    final lang = room.language?.trim();
                    final langOk = lang != null && lang.length == 2;
                    return ExpressiveCard(
                      margin: const EdgeInsets.fromLTRB(12, 3, 12, 3),
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        leading: ExpressiveIconBadge(
                          icon: Icons.forum_outlined,
                          size: 44,
                          iconSize: 22,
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
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: tg.textSecondary),
                              ),
                          ],
                        ),
                        isThreeLine: room.description.isNotEmpty,
                        trailing: _joining == room.address
                            ? SizedBox.square(
                                dimension: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  semanticsLabel: l10n.joining,
                                ),
                              )
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (room.numberOfUsers > 0)
                                    Text(
                                      '${room.numberOfUsers}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(color: tg.textSecondary),
                                    ),
                                  if (langOk)
                                    Text(
                                      lang.toUpperCase(),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: tg.accent,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                ],
                              ),
                        onTap: _joining == null
                            ? () => unawaited(_join(room))
                            : null,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
