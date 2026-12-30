// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/room_presentation.dart';

/// Index eligible members once per roster. Only build the grids when tapped.
ReadSummary groupReadSummary<T>(
  BuildContext context, {
  required Map<String, T> members,
  required Set<String> readers,
  required Widget Function(List<T>) grid,
  int? total,
  List<T> extraReaders = const [],
}) {
  final count = readers.length < members.length
      ? readers.where(members.containsKey).length
      : members.keys.where(readers.contains).length;
  final size = math.max(total ?? 0, members.length + extraReaders.length);
  return (
    fraction: size == 0 ? 0.0 : (count + extraReaders.length) / size,
    showDetails: () {
      final read = <T>[];
      final unread = <T>[];
      members.forEach((id, member) {
        (readers.contains(id) ? read : unread).add(member);
      });
      read.addAll(extraReaders);
      unawaited(
        _showGroupReadSheet(context, read: grid(read), unread: grid(unread)),
      );
    },
  );
}

Future<void> _showGroupReadSheet(
  BuildContext context, {
  required Widget read,
  required Widget unread,
}) {
  return showAdaptivePanel<void>(
    context: context,
    size: FormSize.large,
    title: context.l10n.readReceipts,
    scrollable: false,
    builder: (context) {
      final l10n = context.l10n;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _heading(context.appText.sectionHeader, l10n.deliveryRead),
              read,
              _heading(context.appText.sectionHeader, l10n.unread),
              unread,
            ],
          ),
        ),
      );
    },
  );
}

Widget _heading(TextStyle style, String label) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(8, 12, 16, 4),
    child: Text(label, style: style),
  );
}
