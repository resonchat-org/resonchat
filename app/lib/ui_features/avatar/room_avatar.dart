// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/avatar/avatar_circle.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar_provider.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';

/// Mounted only when the room has no usable photo. Individual tiles share the
/// same image providers as the member list, and never load a whole roster.
class RoomAvatarMosaic extends ConsumerWidget {
  const RoomAvatarMosaic(this.chat, {super.key});

  final ChatRef chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(accountSessionProvider(chat.accountId));
    final tiles = switch (session) {
      XmppSession() => [
        for (final (:jid, :nick) in ref.watch(
          xmppRoomAvatarMembersProvider(chat),
        ))
          Consumer(
            child: InitialAvatar.tile(title: nick, address: jid),
            builder: (_, ref, fallback) {
              final key = (accountId: chat.accountId, jid: jid);
              return AvatarPhoto(
                bytes: ref.watch(xmppAvatarProvider(key)).value,
                fallback: fallback!,
              );
            },
          ),
      ],
      MatrixSession() => [
        for (final user in ref.watch(matrixRoomAvatarMembersProvider(chat)))
          Consumer(
            child: InitialAvatar.tile(
              title: user.calcDisplayname(),
              address: user.id,
            ),
            builder: (_, ref, fallback) => AvatarPhoto(
              bytes: watchMatrixThumbnail(ref, session, user.avatarUrl),
              fallback: fallback!,
            ),
          ),
      ],
      _ => const <Widget>[],
    };
    // A single portrait would make the room look like a direct conversation.
    if (tiles.length < 2) return const GroupAvatarPlaceholder();
    Widget pair(Widget top, Widget bottom) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 1,
      children: [
        Expanded(child: top),
        Expanded(child: bottom),
      ],
    );
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: Row(
            textDirection: TextDirection.ltr,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 1,
            children: [
              Expanded(
                child: tiles.length == 4 ? pair(tiles[0], tiles[2]) : tiles[0],
              ),
              Expanded(
                child: tiles.length == 2
                    ? tiles[1]
                    : pair(tiles[1], tiles.last),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
