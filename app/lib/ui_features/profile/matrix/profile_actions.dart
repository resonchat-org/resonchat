// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/avatar/avatar_editor.dart';
import 'package:resonchat/ui_features/dialogs/text_input_dialog.dart';

/// Shared page lifecycle, progress and dialog controls for Matrix profiles.
mixin MatrixProfileActions<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  MatrixSession get session;
  bool busy = false;
  late final StreamSubscription<void> sub;

  @override
  void initState() {
    super.initState();
    sub = session.roomChanges.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    sub.cancel();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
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

  Widget action(String label, Future<void> Function() fn) =>
      ListTile(title: Text(label), onTap: busy ? null : () => run(fn));
  Widget prompt(
    String label,
    Future<void> Function(String) fn, {
    String? hint,
    bool secret = false,
  }) => action(label, () async {
    final value = await showTextInputDialog(
      context,
      label,
      hint: hint,
      secret: secret,
    );
    if (mounted && value != null && value.isNotEmpty) await fn(value);
  });
  AppLocalizations get l10n => context.l10n;

  Widget profileAvatar(
    Widget avatar, {
    Future<void> Function(mx.MatrixFile)? publish,
  }) {
    return Center(
      child: Padding(
        padding: avatarCameraBadgePadding(48),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            avatar,
            if (publish != null)
              AvatarCameraBadge(
                avatarRadius: 48,
                tooltip: l10n.changeAvatar,
                onPressed: busy
                    ? null
                    : () => run(() async {
                        final picked = await pickAvatar(context);
                        if (picked == null || !mounted) return;
                        final file = mx.MatrixFile.fromMimeType(
                          bytes: picked.bytes,
                          name: picked.name,
                        );
                        await publish(file);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(l10n.avatarPublished)),
                          );
                        }
                      }),
              ),
          ],
        ),
      ),
    );
  }
}
