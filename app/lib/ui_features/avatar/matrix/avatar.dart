// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/avatar/avatar_circle.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar_provider.dart';

class MatrixAvatar extends ConsumerWidget {
  MatrixAvatar(
    this.session,
    this.uri, {
    super.key,
    this.radius = 20,
    required String address,
    required String title,
  }) : fallback = InitialAvatar(title: title, address: address, radius: radius);

  const MatrixAvatar.space(
    this.session,
    this.uri, {
    super.key,
    this.radius = 20,
  }) : fallback = const GroupAvatarPlaceholder();

  final MatrixSession session;
  final Uri? uri;
  final double radius;
  final Widget fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AvatarCircle(
    bytes: watchMatrixThumbnail(ref, session, uri),
    radius: radius,
    fallback: fallback,
  );
}
