// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// App-wide text scale preference (Conversations / monocles font size).
// Applied through MediaQuery.textScaler so every page scales together.

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart' show globalDatabaseProvider;

/// Text scale presets shared by all accounts and workspaces.
enum AppTextSize {
  small(0.85),
  normal(1.0),
  large(1.15),
  extraLarge(1.3);

  const AppTextSize(this.scale);
  final double scale;

  /// Restores a saved scale, falling back to [normal] for unrecognized values.
  static AppTextSize fromStored(String? raw) {
    final value = double.tryParse(raw ?? '');
    if (value != null) {
      for (final size in values) {
        if ((size.scale - value).abs() < 0.001) return size;
      }
    }
    return normal;
  }
}

final textSizeProvider = NotifierProvider<TextSizeNotifier, AppTextSize>(
  TextSizeNotifier.new,
);

/// Keeps an in-progress size change from being overwritten by a late preference
/// read.
class TextSizeNotifier extends Notifier<AppTextSize> {
  bool _edited = false;

  @override
  AppTextSize build() {
    _load();
    return AppTextSize.normal;
  }

  Future<void> _load() async {
    try {
      final raw = await ref
          .read(globalDatabaseProvider)
          .preferencesDao
          .textScale();
      // A drag before the initial read completes takes precedence.
      if (ref.mounted && !_edited) state = AppTextSize.fromStored(raw);
    } catch (_) {
      // Keep the default when preferences are unavailable.
    }
  }

  /// Applies [size] immediately and then persists it for the next launch.
  Future<void> setSize(AppTextSize size) async {
    if (size == state) return;
    _edited = true;
    state = size;
    await ref
        .read(globalDatabaseProvider)
        .preferencesDao
        .setTextScale(size.scale.toString());
  }
}

/// Keep the platform's per-font-size curve, including Android nonlinear scaling.
class _AppTextScaler extends TextScaler {
  const _AppTextScaler(this.system, this.factor);

  final TextScaler system;
  final double factor;

  @override
  double scale(double fontSize) => system.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _AppTextScaler &&
      system == other.system &&
      factor == other.factor;

  @override
  int get hashCode => Object.hash(system, factor);
}

/// Applies the selected text size to the media query inherited by [child].
class AppTextScale extends ConsumerWidget {
  const AppTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = ref.watch(textSizeProvider);
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: size == AppTextSize.normal
          ? media
          : media.copyWith(
              textScaler: _AppTextScaler(media.textScaler, size.scale),
            ),
      child: child,
    );
  }
}
