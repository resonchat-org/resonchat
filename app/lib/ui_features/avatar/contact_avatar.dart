// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The avatar circle used everywhere a person appears.
//
// One widget because it is drawn in three places — the chat list, the chat
// header and the profile — and the fallback is the part that has to be
// consistent between them. An avatar that is a coloured initial in the list and
// a grey generic glyph on the profile reads as two different people.
//
// The fallback is drawn in a colour derived from the JID, not in a uniform grey,
// and that is deliberate: "we have no avatar" must not look like "this person
// chose to hide their face". A deterministic per-contact colour also means two
// contacts in the same list are visually distinguishable without a photo,
// which is the actual job the placeholder is doing.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/media/avatar_initial.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/avatar_circle.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar_provider.dart';
import 'package:resonchat/ui_features/avatar/presence_status_dot.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';

export 'package:resonchat/media/avatar_initial.dart';

class ContactAvatar extends ConsumerWidget {
  const ContactAvatar({
    super.key,
    required this.jid,
    this.chatKey,
    this.accountId,
    required this.title,
    this.roomFallback,
    this.radius = AppDimens.avatarChats / 2,
    this.hero = false,
    this.showPresence = false,
    this.presence,
  }) : assert((chatKey == null) != (accountId == null)),
       assert(roomFallback == null || (chatKey != null && !showPresence));

  final String jid;
  final String? chatKey, accountId;

  /// The display name. Falls back to the JID when empty.
  final String title;

  /// Only groups replace the personal initial with a member mosaic.
  final Widget? roomFallback;

  final double radius;

  /// Wrapped in a [Hero] so the circle carries across the chat transition.
  final bool hero;

  /// When true, draw the corner status dot (1:1 only; never for group chats).
  final bool showPresence;

  /// RFC 6121 availability; null = offline (grey dot). Ignored unless
  /// [showPresence] is true.
  final PresenceShow? presence;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ChatRef.tryParse(chatKey);
    final owner = accountId ?? chat!.accountId;
    final session = ref.watch(accountSessionProvider(owner));
    final photo = switch (session) {
      MatrixSession() when chat != null => ref.watch(
        matrixRoomAvatarProvider(chat),
      ),
      MatrixSession() => ref.watch(
        matrixUserAvatarProvider((accountId: owner, userId: jid)),
      ),
      XmppSession() => ref.watch(
        xmppAvatarProvider((accountId: owner, jid: jid)),
      ),
      _ => null,
    };
    // Wait for the cached room photo before subscribing to member avatars.
    final resolved = photo?.hasValue == true || photo?.hasError == true;
    final circle = AvatarCircle(
      bytes: photo?.value,
      radius: radius,
      fallback: roomFallback == null
          ? InitialAvatar(title: title, address: jid, radius: radius)
          : resolved
          ? roomFallback!
          : const GroupAvatarPlaceholder(),
    );
    // An offline peer has a grey dot. A former Matrix DM has no peer.
    final withDot =
        showPresence &&
            (session is! MatrixSession ||
                chat == null ||
                ref.watch(
                  contactPresenceProvider(chat.key)
                      .select((p) => p.value != null),
                ))
        ? avatarWithPresence(circle, radius, presence)
        : circle;
    if (!hero) return withDot;
    return Hero(tag: (owner, jid), child: withDot);
  }
}

class InitialAvatar extends StatelessWidget {
  const InitialAvatar({
    super.key,
    required this.title,
    required this.address,
    required double this.radius,
  });

  /// The mosaic clips the whole group; each initial fills its rectangular tile.
  const InitialAvatar.tile({
    super.key,
    required this.title,
    required this.address,
  }) : radius = null;

  final String title, address;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final colour = tintFor(address, context.appColors.accent);
    final initial = avatarInitial(title, address);
    final radius = this.radius;
    if (radius == null) {
      return ColoredBox(
        color: avatarFill(colour),
        child: FractionallySizedBox(
          widthFactor: .7,
          heightFactor: .65,
          child: FittedBox(
            child: Text(
              initial,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: colour),
            ),
          ),
        ),
      );
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: avatarFill(colour),
      child: Text(
        initial,
        style: TextStyle(
          color: colour,
          fontSize: radius * 0.8,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
