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
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/list_search_field.dart';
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
    final nickCtrl = TextEditingController(
      text: session.account.userId.split('@').first,
    );
    final nick = await showAdaptiveForm<String>(
      context: context,
      builder: (ctx) => AdaptiveDialog(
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
              style: Theme.of(ctx).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant),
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
      DesktopWindows.finish(context, key);
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.error == null
                ? l10n.noAccountReady
                : describeRoomJoinError(l10n, result.error),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Builder(
          builder: (anchor) {
            String label(ChannelDiscoveryMethod method) =>
                method == ChannelDiscoveryMethod.jabberNetwork
                ? l10n.channelDiscoveryJabberNetwork
                : l10n.channelDiscoveryLocalServer;
            return ListTile(
              title: Text(l10n.channelDiscoveryMethod),
              subtitle: Text(label(_method)),
              trailing: const Icon(Icons.arrow_drop_down),
              onTap: () async {
                final m = await pickOption(
                  anchor,
                  title: l10n.channelDiscoveryMethod,
                  options: ChannelDiscoveryMethod.values,
                  current: _method,
                  label: label,
                );
                if (m == null || !mounted || m == _method) return;
                setState(() {
                  _method = m;
                  _searchKey = null;
                });
                await saveChannelDiscoveryMethod(m);
                if (mounted && _method == m) _search();
              },
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: ListSearchField(
            controller: _query,
            hint: l10n.searchChannels,
            onSubmitted: (_) => _search(),
          ),
        ),
        if (loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: !_ready
              ? const Center(child: CircularProgressIndicator())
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
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (room.numberOfUsers > 0)
                              Text(
                                '${room.numberOfUsers}',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: tg.textSecondary),
                              ),
                            if (langOk)
                              Text(
                                lang.toUpperCase(),
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: tg.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                          ],
                        ),
                        onTap: () => unawaited(_join(room)),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
