// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/spaces.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/reorder_controls.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/mobile_tab_route.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/room/matrix/join_request.dart';
import 'package:resonchat/ui_features/room/matrix/room_profile_page.dart';
import 'package:resonchat/ui_features/spaces/matrix/spaces_viewmodel.dart';

void showMatrixSpaces(
  BuildContext context,
  MatrixSession session, [
  String? id,
]) {
  AppNavigator.of(context).openTaskForResult<void>(
    DesktopTask.spaces,
    (_) => MatrixSpacesPage(session, id),
  );
}

class SpacesTab extends ConsumerWidget {
  const SpacesTab({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(spaceSessionsProvider);
    if (sessions.isEmpty) return const SizedBox.shrink();
    if (sessions.length == 1) {
      return MatrixSpacesPage(
        sessions.single,
        null,
        topLevel: true,
        key: ObjectKey(sessions.single),
      );
    }
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(context.l10n.matrixSpaces),
      ),
      body: MobileTabBody(
        child: ListView(
          children: [
            for (final session in sessions)
              ListTile(
                leading: const Icon(Icons.hub_outlined),
                title: Text(session.account.label),
                subtitle: Text(session.account.userId),
                onTap: () => showMatrixSpaces(context, session),
              ),
          ],
        ),
      ),
    );
  }
}

enum _LinkAction { suggest, parent, move, remove }

class MatrixSpacesPage extends ConsumerStatefulWidget {
  const MatrixSpacesPage(
    this.session,
    this.id, {
    super.key,
    this.topLevel = false,
  });
  final bool topLevel;
  final MatrixSession session;
  final String? id;
  @override
  ConsumerState<MatrixSpacesPage> createState() => _MatrixSpacesPageState();
}

class _MatrixSpacesPageState extends ConsumerState<MatrixSpacesPage> {
  MatrixSession get session => widget.session;
  AppLocalizations get l10n => context.l10n;
  bool busy = false;
  final requested = <String>{};
  SpaceScope get scope => (session: session, id: widget.id);
  MatrixSpacesViewModel get model =>
      ref.read(matrixSpacesProvider(scope).notifier);
  SpaceHierarchy get hierarchy => ref.read(matrixSpacesProvider(scope));

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } on PartialSpaceChange {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.spacePartial)));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              describeRoomError(l10n, error, l10n.matrixActionFailed),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> create([mx.Room? parent]) async {
    final name = await showTextInputDialog(context, l10n.matrixCreateSpace);
    if (!mounted || name == null || name.isEmpty) return;
    final id = await model.create(name, parent);
    if (mounted) showMatrixSpaces(context, session, id);
  }

  Future<void> join(String address, [List<String>? via]) async {
    final key = await model.join(address, via);
    if (mounted) openChat(context, key);
  }

  Future<void> add(mx.Room space) async {
    final links = SpaceLinks(space);
    final choices = model.candidates(space);
    final id = await chooseRoom(choices);
    if (mounted && id != null) await links.add(id);
  }

  Future<String?> chooseRoom(List<mx.Room> choices) async {
    if (choices.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noMatchingConversations)));
      return null;
    }
    return showAdaptivePanel<String>(
      context: context,
      size: FormSize.large,
      title: context.l10n.selectConversation,
      scrollable: false,
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          itemCount: choices.length,
          itemBuilder: (_, i) {
            final room = choices[i];
            return ListTile(
              title: Text(session.rooms.displayName(room)),
              subtitle: Text(room.id),
              onTap: () => Navigator.pop(ctx, room.id),
            );
          },
        ),
      ),
    );
  }

  Future<void> reorder(mx.Room space) async {
    final ids = space.spaceChildren
        .map((child) => child.roomId)
        .whereType<String>()
        .toList();
    // Keep the edited order stable while room updates arrive.
    final names = <String, String>{};
    for (final id in ids) {
      final room = session.room(id);
      names[id] = room == null
          ? hierarchy[id]?.name ?? id
          : session.rooms.displayName(room);
    }
    final save = await showAdaptiveForm<bool>(
      size: FormSize.large,
      context: context,
      builder: (ctx) => AdaptiveDialog(
        scrollable: false,
        title: Text(l10n.spaceOrder),
        content: SizedBox(
          width: 380,
          height: 360,
          child: StatefulBuilder(
            builder: (_, refresh) {
              void move(int from, int to) =>
                  refresh(() => ids.insert(to, ids.removeAt(from)));
              return ReorderableListView.builder(
                itemCount: ids.length,
                buildDefaultDragHandles: false,
                onReorderItem: move,
                itemBuilder: (_, i) {
                  final id = ids[i];
                  return ListTile(
                    key: ValueKey(id),
                    title: Text(
                      names[id]!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: ReorderControls(
                      index: i,
                      count: ids.length,
                      onReorder: move,
                    ),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.save),
          ),
        ],
      ),
    );
    if (mounted && save == true) await SpaceLinks(space).order(ids);
  }

  Future<void> remove(mx.Room space, String id, String title) async {
    final ok = await showConfirmationDialog(
      context,
      title: l10n.matrixRemoveRoom,
      body: title,
      destructive: true,
    );
    if (mounted && ok) await SpaceLinks(space).remove(id);
  }

  Widget linkMenu(
    mx.Room space,
    String id,
    String title,
    mx.Room? room,
    bool editable,
  ) {
    final links = SpaceLinks(space);
    final suggested =
        space.getState(mx.EventTypes.SpaceChild, id)?.content['suggested'] ==
        true;
    final parent = room?.spaceParents.any((p) => p.roomId == space.id) == true;
    final canParent =
        room != null && room.canChangeStateEvent(mx.EventTypes.SpaceParent);
    if (!editable && !canParent) return const SizedBox.shrink();
    return PopupMenuButton<_LinkAction>(
      itemBuilder: (_) => [
        if (editable)
          CheckedPopupMenuItem(
            value: _LinkAction.suggest,
            checked: suggested,
            child: Text(l10n.spaceSuggested),
          ),
        if (canParent)
          CheckedPopupMenuItem(
            value: _LinkAction.parent,
            checked: parent,
            child: Text(l10n.spaceParent),
          ),
        if (editable && room?.membership == mx.Membership.join)
          PopupMenuItem(value: _LinkAction.move, child: Text(l10n.spaceMove)),
        if (editable)
          PopupMenuItem(
            value: _LinkAction.remove,
            child: Text(l10n.matrixRemoveRoom),
          ),
      ],
      onSelected: (choice) => run(() async {
        switch (choice) {
          case _LinkAction.suggest:
            await links.update(id, {'suggested': !suggested});
          case _LinkAction.parent:
            await links.setParent(room!, !parent);
          case _LinkAction.remove:
            await remove(space, id, title);
          case _LinkAction.move:
            final dest = await chooseRoom(model.destinations(space, id));
            if (mounted && dest != null) {
              await links.move(id, session.rooms.room(dest));
            }
        }
      }),
    );
  }

  Widget childTile(mx.Room space, String id, List<String> via, bool editable) {
    final room = session.room(id);
    final joined = room?.membership == mx.Membership.join;
    final knock =
        room?.membership != mx.Membership.invite &&
        hierarchy[id]?.requiresApproval == true;
    final pending =
        knock &&
        (requested.contains(id) || room?.membership == mx.Membership.knock);
    final title = room == null
        ? hierarchy[id]?.name ?? id
        : session.rooms.displayName(room);
    return ListTile(
      leading: Icon(room?.isSpace == true ? Icons.hub_outlined : Icons.tag),
      title: Text(title),
      subtitle: title == id ? null : Text(id),
      onTap: joined
          ? () => openChat(context, session.rooms.refFor(id).key)
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!joined)
            TextButton(
              onPressed: pending
                  ? null
                  : () => run(() async {
                      if (!knock) return join(id, via);
                      if (await requestMatrixJoin(
                        context,
                        session,
                        id,
                        via: via,
                      )) {
                        requested.add(id);
                      }
                    }),
              child: Text(
                pending
                    ? l10n.joinRequested
                    : knock
                    ? l10n.requestJoin
                    : l10n.join,
              ),
            ),
          linkMenu(space, id, title, room, editable),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(matrixSpacesProvider(scope));
    return StreamBuilder(
      stream: session.roomChanges,
      builder: (context, _) {
        final id = widget.id;
        final space = id == null ? null : session.room(id);
        final edit =
            space?.canChangeStateEvent(mx.EventTypes.SpaceChild) == true;
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !widget.topLevel,
            title: Text(
              space == null
                  ? l10n.matrixSpaces
                  : session.rooms.displayName(space),
            ),
            actions: [
              if (space != null)
                IconButton(
                  icon: const Icon(Icons.settings_outlined),
                  tooltip: l10n.settings,
                  onPressed: busy
                      ? null
                      : () async {
                          final left = await AppNavigator.of(context)
                              .openTaskForResult<bool>(
                                DesktopTask.roomProfile,
                                (_) => MatrixRoomProfilePage(
                                  session,
                                  roomId: space.id,
                                ),
                              );
                          if (left == true &&
                              context.mounted &&
                              ModalRoute.isCurrentOf(context) == true) {
                            DesktopWindows.finish(context);
                          }
                        },
                ),
            ],
          ),
          body: MobileTabBody(
            child: ExpressiveBackdrop(
              child: AbsorbPointer(
                absorbing: busy,
                child: ListView(
                  padding: const EdgeInsets.only(top: 4, bottom: 32),
                  children: [
                    if (busy) const LinearProgressIndicator(),
                    if (id == null) ...[
                      ListTile(
                        leading: const Icon(Icons.add),
                        title: Text(l10n.matrixCreateSpace),
                        onTap: () => run(create),
                      ),
                      ListTile(
                        leading: const Icon(Icons.login),
                        title: Text(l10n.matrixJoinSpace),
                        onTap: () => run(() async {
                          final input = await showTextInputDialog(
                            context,
                            l10n.roomAddress,
                            hint: '#space:example.org',
                          );
                          if (mounted && input != null && input.isNotEmpty) {
                            await join(matrixScanAddress(input) ?? input);
                          }
                        }),
                      ),
                      for (final room in model.spaces)
                        ListTile(
                          leading: MatrixAvatar.space(session, room.avatar),
                          title: Text(session.rooms.displayName(room)),
                          subtitle: Text(room.id),
                          onTap: () =>
                              showMatrixSpaces(context, session, room.id),
                        ),
                    ] else if (space != null &&
                        space.isSpace &&
                        space.membership == mx.Membership.join) ...[
                      SelectableText(space.id, textAlign: TextAlign.center),
                      if (space.topic.isNotEmpty)
                        ListTile(title: Text(space.topic)),
                      for (final parent in space.spaceParents)
                        if (parent.roomId case final parentId?)
                          if (session.room(parentId) case final room?
                              when room.membership == mx.Membership.join &&
                                  room.isSpace)
                            ListTile(
                              leading: const Icon(Icons.arrow_upward),
                              title: Text(session.rooms.displayName(room)),
                              onTap: () =>
                                  showMatrixSpaces(context, session, parentId),
                            ),
                      if (edit) ...[
                        ListTile(
                          leading: const Icon(Icons.create_new_folder_outlined),
                          title: Text(l10n.createSubspace),
                          onTap: () => run(() => create(space)),
                        ),
                        if (space.spaceChildren.length > 1)
                          ListTile(
                            leading: const Icon(Icons.reorder),
                            title: Text(l10n.spaceOrder),
                            onTap: () => run(() => reorder(space)),
                          ),
                        ListTile(
                          leading: const Icon(Icons.add_link),
                          title: Text(l10n.matrixAddRoom),
                          onTap: () => run(() => add(space)),
                        ),
                      ],
                      for (final child in space.spaceChildren)
                        if (child.roomId case final childId?)
                          childTile(space, childId, child.via, edit),
                    ] else
                      ListTile(title: Text(l10n.matrixSpaceUnavailable)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
