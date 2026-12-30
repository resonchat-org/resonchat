// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/untracker/image_metadata.dart';
import 'package:resonchat/untracker/media_metadata.dart';
import 'package:resonchat/untracker/prefs.dart';
import 'package:resonchat/untracker/untracker.dart';

Future<T?> _chooseContent<T extends Object>(
  BuildContext context,
  T original,
  T? cleaned,
  String message,
) {
  final l10n = context.l10n;
  return showAdaptiveForm<T>(
    size: FormSize.confirmation,
    context: context,
    builder: (ctx) => AdaptiveDialog(
      title: Text(l10n.trackingWarning),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, original),
          child: Text(l10n.trackingSendOriginal),
        ),
        if (cleaned != null)
          TextButton(
            onPressed: () => Navigator.pop(ctx, cleaned),
            child: Text(l10n.trackingSendSafely),
          ),
      ],
    ),
  );
}

Future<Uint8List?> prepareMediaForSend(
  BuildContext context,
  Uint8List raw,
) async {
  final enabled = await loadRemoveTrackingEnabled();
  if (!context.mounted) return null;
  if (!enabled) return raw;
  final image = imageHasRemovableMetadata(raw);
  Uint8List? cleaned;
  try {
    cleaned = image ? stripImageMetadata(raw) : stripMediaTags(raw);
    if (cleaned == null) return raw;
    if (image && imageHasRemovableMetadata(cleaned)) cleaned = null;
  } on FormatException {
    cleaned = null;
  }
  final l10n = context.l10n;

  final message = cleaned == null
      ? (image ? l10n.trackingExifStripFailed : l10n.metadataFailed)
      : (image ? l10n.trackingExifDetected : l10n.metadataFound);
  return _chooseContent(context, raw, cleaned, message);
}

Future<String?> prepareBodyForSend(BuildContext context, String raw) async {
  final enabled = await loadRemoveTrackingEnabled();
  if (!context.mounted) return null;
  if (!enabled) return raw;
  final untracker = Untracker(raw);
  if (!untracker.inspect()) return raw;
  return checkTrackedText(context, raw, untracker.untrack);
}

/// Retain the progress route itself. The check may finish before its first
/// frame or while a cancelled dialog is still animating out.
Future<String?> checkTrackedText(
  BuildContext context,
  String raw,
  Future<UntrackResult> Function() check,
) async {
  final l10n = context.l10n;
  final navigator = Navigator.of(context);
  final route = adaptiveFormRoute<void>(
    size: FormSize.confirmation,
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AdaptiveDialog(
      content: Text(l10n.trackingChecking),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(l10n.cancel),
        ),
      ],
    ),
  );
  final dismissed = navigator.push(route);
  UntrackResult? result;
  try {
    result = await Future.any([
      check(),
      dismissed.then<UntrackResult?>((_) => null),
    ]);
  } catch (_) {
    // A failed lookup still requires explicit consent to send the original.
  }
  if (!navigator.mounted || !route.isActive) return null;
  navigator.removeRoute(route);
  if (!context.mounted) return null;
  final cleaned = result?.text;
  return _chooseContent(
    context,
    raw,
    cleaned,
    cleaned == null
        ? l10n.trackingNetworkError
        : l10n.trackingWarningDetected(cleaned),
  );
}
