// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';

/// Share one availability check between the header, profile and history rows.
/// Media updates (for instance the active speaker) do not rebuild chat lists.
final callEntryProvider = Provider.autoDispose.family<CallEntry?, ChatRef>((
  ref,
  chat,
) {
  calls.entries.addListener(ref.invalidateSelf);
  ref.onDispose(() => calls.entries.removeListener(ref.invalidateSelf));
  if (!calls.enabled) return null;
  final service = ref.watch(accountSessionProvider(chat.accountId))?.calls;
  if (service == null || !service.canCall(chat.conversationId)) return null;
  return CallEntry._(
    service,
    chat.conversationId,
    service.ongoing(chat.conversationId),
    calls.available,
  );
});

class CallEntry {
  const CallEntry._(this._service, this._room, this.active, this.available);
  final CallService _service;
  final String _room;
  final bool active, available;

  String label(
    AppLocalizations l, {
    required bool group,
    bool callback = false,
  }) {
    if (group) return active ? l.callGroupJoin : l.callGroupStart;
    if (active) return l.callJoin;
    if (callback) return l.callBack;
    return _service.supportsVideo ? l.callOptions : l.callVoice;
  }

  Future<void> dial(
    BuildContext context, {
    required bool group,
    bool confirm = false,
  }) async {
    if (!available || !calls.available) return;
    final l = context.l10n;
    final generation = calls.generation;
    final video = _service.supportsVideo || confirm
        ? await showModalBottomSheet<bool>(
            context: context,
            showDragHandle: true,
            useSafeArea: true,
            builder: (sheet) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (group)
                    ListTile(
                      title: Text(label(l, group: true)),
                      subtitle: Text(l.callGroupPrivacy),
                    ),
                  ListTile(
                    leading: const Icon(Icons.call),
                    title: Text(active ? l.callJoinAudio : l.callVoice),
                    onTap: () => Navigator.pop(sheet, false),
                  ),
                  if (_service.supportsVideo)
                    ListTile(
                      leading: const Icon(Icons.videocam),
                      title: Text(active ? l.callJoinVideo : l.callVideo),
                      onTap: () => Navigator.pop(sheet, true),
                    ),
                ],
              ),
            ),
          )
        : false;
    if (video == null ||
        !context.mounted ||
        !calls.available ||
        generation != calls.generation) {
      return;
    }
    try {
      // An expired group call must not turn a join into a new room invitation.
      if (active && !_service.ongoing(_room)) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.callEnded)));
        calls.refreshEntries();
        return;
      }
      await _service.startCall(_room, video: video);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.callFailed)));
      }
    }
  }
}

enum _Placement { toolbar, banner, profile }

class CallButton extends ConsumerWidget {
  const CallButton(this.chat, {super.key, this.group = false})
    : _placement = _Placement.toolbar;
  const CallButton.groupBanner(this.chat, {super.key})
    : group = true,
      _placement = _Placement.banner;
  const CallButton.profile(this.chat, {super.key, this.group = false})
    : _placement = _Placement.profile;
  final _Placement _placement;
  final bool group;
  final ChatRef chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref.watch(callEntryProvider(chat));
    if (entry == null) return const SizedBox.shrink();
    final l = context.l10n;
    final active = entry.active;
    final dial = entry.available
        ? () => entry.dial(context, group: group)
        : null;
    final label = entry.label(l, group: group);
    final icon = Icon(
      active
          ? Icons.phone_in_talk
          : group
          ? Icons.groups_outlined
          : Icons.call_outlined,
      color: active ? Theme.of(context).colorScheme.primary : null,
    );
    switch (_placement) {
      case _Placement.banner:
        if (!active || dial == null) return const SizedBox.shrink();
        return Material(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: ListTile(
            dense: true,
            leading: icon,
            title: Text(l.callOngoing),
            trailing: Text(label),
            onTap: dial,
          ),
        );
      case _Placement.profile:
        return ListTile(
          leading: icon,
          title: Text(label),
          enabled: dial != null,
          onTap: dial,
        );
      case _Placement.toolbar:
        if (group && active) return const SizedBox.shrink();
        return IconButton(tooltip: label, icon: icon, onPressed: dial);
    }
  }
}
