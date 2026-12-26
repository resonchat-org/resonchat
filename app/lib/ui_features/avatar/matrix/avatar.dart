// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/protocols/matrix/avatar.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/avatar/avatar_circle.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';

class MatrixAvatar extends StatefulWidget {
  const MatrixAvatar(
    this.session,
    this.uri, {
    super.key,
    this.radius = 20,
    this.group = false,
    this.member,
  });
  final MatrixSession session;
  final Uri? uri;
  final double radius;
  final bool group;
  final ({String address, String name})? member;

  @override
  State<MatrixAvatar> createState() => _MatrixAvatarState();
}

class _MatrixAvatarState extends State<MatrixAvatar> {
  late Future<Uint8List?> _image = _load();

  Future<Uint8List?> _load() => matrixThumbnail(widget.session, widget.uri);

  @override
  void didUpdateWidget(MatrixAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session || widget.uri != oldWidget.uri) {
      _image = _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    key: ObjectKey(_image),
    future: _image,
    builder: (context, snapshot) {
      return AvatarCircle(
        bytes: snapshot.data,
        radius: widget.radius,
        fallback: widget.member == null
            ? CircleAvatar(
                radius: widget.radius,
                child: Icon(
                  widget.group ? Icons.group : Icons.person,
                  size: widget.radius,
                ),
              )
            : InitialAvatar(
                title: widget.member!.name,
                address: widget.member!.address,
                radius: widget.radius,
              ),
      );
    },
  );
}
