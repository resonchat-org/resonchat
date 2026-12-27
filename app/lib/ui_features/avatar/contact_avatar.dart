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
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/avatar_circle.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar_provider.dart';
import 'package:resonchat/ui_features/avatar/presence_status_dot.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';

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

/// Placeholder fill: the tint at 22% over white.
///
/// The circle stays opaque. A translucent tint would show the page, or an
/// account halo, through the letter.
Color avatarFill(Color colour) =>
    Color.alphaBlend(colour.withValues(alpha: 0.22), Colors.white);

/// A stable colour for [jid], derived from the JID itself.
///
/// Deterministic from the address rather than from the display name, because a
/// contact can rename themselves: the circle beside their name would otherwise
// change colour when they changed their nickname, which looks like a different
/// person arrived.
Color tintFor(String jid, Color fallback) {
  var hash = 0;
  for (final unit in jid.toLowerCase().codeUnits) {
    // FNV-1a: small, well-distributed, and cheap enough to run on every list
    // row without a visible cost.
    hash = ((hash ^ unit) * 0x01000193) & 0x7FFFFFFF;
  }
  if (hash == 0) return fallback;
  final hue = (hash % 360).toDouble();
  return HSLColor.fromAHSL(1, hue, 0.55, 0.5).toColor();
}

/// The initial letter shown when there is no avatar.
///
/// Uses the nickname when the contact has one, so "Alex Chen" gives A rather
/// than the X of a bare JID — the whole point of a nickname is that it should
/// be what identifies the person.
String avatarInitial(String title, String jid) {
  final source = title.trim().isNotEmpty ? title.trim() : jid;
  if (source.isEmpty) return '?';
  // Find the first letter rather than taking source[0]: a nickname in Chinese,
  // Japanese or Korean starts with a character whose first UTF-16 unit is a
  // lone surrogate, and `substring(0, 1)` on that produces a broken glyph.
  for (final rune in source.runes) {
    if (_isLetter(rune)) return String.fromCharCode(rune).toUpperCase();
  }
  return String.fromCharCode(source.runes.first).toUpperCase();
}

bool _isLetter(int rune) {
  // Latin, Greek, Cyrillic, Hebrew, Arabic and the CJK-ish ranges we actually
  // meet. Numbers and punctuation are skipped so a nickname like "404" still
  // falls through to something readable rather than showing "4".
  return (rune >= 0x41 && rune <= 0x5A) ||
      (rune >= 0x61 && rune <= 0x7A) ||
      (rune >= 0xC0 && rune <= 0x24F) ||
      (rune >= 0x370 && rune <= 0x5FF) ||
      (rune >= 0x600 && rune <= 0x6FF) ||
      (rune >= 0x4E00 && rune <= 0x9FFF) ||
      (rune >= 0x3040 && rune <= 0x30FF) ||
      (rune >= 0xAC00 && rune <= 0xD7AF);
}
