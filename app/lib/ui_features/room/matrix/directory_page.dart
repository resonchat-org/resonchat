// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/list_search_field.dart';
import 'package:resonchat/ui_features/room/matrix/directory_viewmodel.dart';
import 'package:resonchat/ui_features/room/matrix/join_request.dart';

Future<void> showMatrixDirectory(
  BuildContext context,
  MatrixSession session,
) async {
  final key = await AppNavigator.of(context).openTaskForResult<String>(
    DesktopTask.publicDirectory,
    (_) => MatrixDirectory(session),
  );
  if (key != null && context.mounted) openChat(context, key);
}

class MatrixDirectory extends ConsumerStatefulWidget {
  const MatrixDirectory(this.session, {super.key});
  final MatrixSession session;
  @override
  ConsumerState<MatrixDirectory> createState() => _MatrixDirectoryState();
}

class _MatrixDirectoryState extends ConsumerState<MatrixDirectory> {
  final requested = <String>{};
  String? joining;
  MatrixSession get session => widget.session;
  MatrixDirectoryViewModel get model =>
      ref.read(matrixDirectoryProvider(session).notifier);

  Future<void> enter(mx.PublishedRoomsChunk room, bool knock) async {
    if (joining != null) return;
    setState(() => joining = room.roomId);
    try {
      final via = model.via;
      if (knock) {
        if (await requestMatrixJoin(context, session, room.roomId, via: via)) {
          requested.add(room.roomId);
        }
        return;
      }
      final key = await model.join(room.roomId);
      if (mounted && key != null) DesktopWindows.finish(context, key);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.matrixJoinFailed)));
      }
    } finally {
      if (mounted) setState(() => joining = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(matrixDirectoryProvider(session));
    final list = state.page?.rooms ?? const <mx.PublishedRoomsChunk>[];
    final loading = state.loading;
    final failed = state.failed;
    final next = state.page?.next;
    return Scaffold(
      appBar: DesktopWindows.isTaskRoot(context)
          ? null
          : AppBar(title: Text(l10n.publicDirectory)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: ListSearchField(
              hint: l10n.searchChannels,

              enabled: !loading,
              onSubmitted: (q) => model.load(search: q),
            ),
          ),
          if (loading || joining != null) const LinearProgressIndicator(),
          Expanded(
            child: StreamBuilder(
              stream: session.roomChanges,
              builder: (context, _) => ListView.builder(
                padding: const EdgeInsets.only(top: 2, bottom: 24),
                itemCount: list.length + 1,
                itemBuilder: (context, i) {
                  if (i == list.length) {
                    if (failed || next != null) {
                      return TextButton(
                        onPressed: loading ? null : () => model.load(),
                        child: Text(failed ? l10n.retry : l10n.loadMore),
                      );
                    }
                    return list.isEmpty && !loading
                        ? ExpressiveEmptyState(
                            icon: Icons.travel_explore_outlined,
                            title: l10n.noChannelsFound,
                          )
                        : const SizedBox.shrink();
                  }
                  final room = list[i];
                  final membership = session.room(room.roomId)?.membership;
                  final joined = membership == mx.Membership.join;
                  final pending =
                      !joined &&
                      membership != mx.Membership.invite &&
                      (requested.contains(room.roomId) ||
                          membership == mx.Membership.knock);
                  final knock =
                      membership != mx.Membership.invite &&
                      (room.joinRule == 'knock' ||
                          room.joinRule == 'knock_restricted');
                  return ExpressiveCard(
                    margin: const EdgeInsets.fromLTRB(12, 3, 12, 3),
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      leading: ExpressiveIconBadge(
                        icon: room.roomType == 'm.space'
                            ? Icons.hub_outlined
                            : Icons.groups_outlined,
                        size: 44,
                        iconSize: 22,
                      ),
                      title: Text(
                        room.name ?? room.canonicalAlias ?? room.roomId,
                      ),
                      subtitle: Text(
                        [
                          room.canonicalAlias ?? room.roomId,
                          if (room.topic != null) room.topic!,
                        ].join('\n'),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: joined
                          ? const Icon(Icons.chevron_right)
                          : Text(
                              pending
                                  ? l10n.joinRequested
                                  : knock
                                  ? l10n.requestJoin
                                  : l10n.join,
                            ),
                      onTap: pending || joining != null
                          ? null
                          : joined
                          ? () => DesktopWindows.finish(
                              context,
                              session.rooms.refFor(room.roomId).key,
                            )
                          : () => enter(room, knock),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
