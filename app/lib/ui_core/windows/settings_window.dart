// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

// Flutter 3.50 still exposes windowing only through internal libraries.
// Keep the experimental dependency confined to this adapter.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'dart:async';

import 'package:flutter/src/foundation/_features.dart' as features;
import 'package:flutter/src/widgets/_window.dart' as native;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/windows/window_entrance.dart';

/// Require both the app and SDK flags. Never force the stable Linux
/// engine into windowing: it can abort the process inside GLX on X11.
bool get nativeWindowsEnabled =>
    const bool.fromEnvironment('RESON_EXPERIMENTAL_WINDOWS') &&
    features.isWindowingEnabled;

/// Anchor the secondary view above the main navigator, below the single
/// ProviderScope. Never run startup, protocol wiring or notifications twice.
class SettingsWindowHost extends StatefulWidget {
  const SettingsWindowHost({super.key, required this.child});
  final Widget child;

  static Future<void>? open(
    BuildContext context,
    String Function(AppLocalizations) title,
    WidgetBuilder content,
    Widget Function(Widget, VoidCallback) wrap,
  ) => context.findAncestorStateOfType<_SettingsWindowHostState>()?.open(
    title,
    content,
    wrap,
  );

  @override
  State<SettingsWindowHost> createState() => _SettingsWindowHostState();
}

class _SettingsWindowHostState extends State<SettingsWindowHost> {
  native.WindowController? _window;

  @override
  void initState() {
    super.initState();
    AppLock.instance.addListener(_lockChanged);
  }

  void _lockChanged() {
    if (AppLock.instance.locked) _window?.destroy();
  }

  late String Function(AppLocalizations) _title;
  late WidgetBuilder _content;
  late Widget Function(Widget, VoidCallback) _wrap;
  late Completer<void> _closed;

  Future<void>? open(
    String Function(AppLocalizations) title,
    WidgetBuilder content,
    Widget Function(Widget, VoidCallback) wrap,
  ) {
    if (!nativeWindowsEnabled || AppLock.instance.locked) {
      return null;
    }
    final existing = _window;
    if (existing != null && !existing.isDestroyed) {
      if (existing.isMinimized) existing.setMinimized(false);
      existing.activate();
      return _closed.future;
    }
    try {
      final closed = Completer<void>();
      late final native.WindowController controller;
      controller = native.WindowController(
        title: title(context.l10n),
        size: const Size(960, 720),
        constraints: const BoxConstraints(minWidth: 660, minHeight: 440),
        delegate: _SettingsDelegate(() {
          closed.complete();
          if (mounted && _window == controller) setState(() => _window = null);
          // The engine may still be notifying controller listeners.
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => controller.dispose(),
          );
        }),
      );
      _closed = closed;
      _title = title;
      _content = content;
      _wrap = wrap;
      setState(() => _window = controller);
      return _closed.future;
    } on Object catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'ResonChat windowing',
        ),
      );
      return null;
    }
  }

  @override
  void dispose() {
    AppLock.instance.removeListener(_lockChanged);
    final window = _window;
    _window = null;
    window?.destroy();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final window = _window;
    final scale = MediaQuery.textScalerOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (window != null) {
      final title = _title(context.l10n);
      if (window.title != title) window.setTitle(title);
    }
    return ViewAnchor(
      view: window == null
          ? null
          : native.Window(
              key: ObjectKey(window),
              controller: window,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: Theme.of(context),
                themeAnimationDuration: Duration.zero,
                locale: Localizations.localeOf(context),
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: scale,
                    disableAnimations:
                        reduceMotion || MediaQuery.disableAnimationsOf(context),
                  ),
                  child: ColoredBox(
                    color: Theme.of(context).colorScheme.surface,
                    child: WindowEntrance(
                      child: ShellOverlay(child: _wrap(child!, window.destroy)),
                    ),
                  ),
                ),
                home: Builder(builder: _content),
              ),
            ),
      child: widget.child,
    );
  }
}

class _SettingsDelegate with native.WindowControllerDelegate {
  _SettingsDelegate(this.onDestroy);
  final VoidCallback onDestroy;

  @override
  void onWindowDestroyed() => onDestroy();
}
