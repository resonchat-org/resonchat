// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/avatar.dart';
import 'package:resonchat/ui/avatar/avatar_circle.dart';

class MatrixAvatar extends StatefulWidget {
  const MatrixAvatar(
    this.client,
    this.uri, {
    super.key,
    this.radius = 20,
    this.group = false,
  });
  final mx.Client client;
  final Uri? uri;
  final double radius;
  final bool group;

  @override
  State<MatrixAvatar> createState() => _MatrixAvatarState();
}

class _MatrixAvatarState extends State<MatrixAvatar> {
  late Future<Uint8List?> _image = _load();

  Future<Uint8List?> _load() => matrixThumbnail(widget.client, widget.uri);

  @override
  void didUpdateWidget(MatrixAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.client != oldWidget.client || widget.uri != oldWidget.uri) {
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
        fallback: CircleAvatar(
          radius: widget.radius,
          child: Icon(
            widget.group ? Icons.group : Icons.person,
            size: widget.radius,
          ),
        ),
      );
    },
  );
}
