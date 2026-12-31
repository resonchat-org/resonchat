// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/main.dart' show App, appNavigatorKey;
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/security/envelope_store_io.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_core/windows/settings_window.dart';
import 'package:resonchat/ui_features/chat/composer/chat_input_bar.dart';
import 'package:resonchat/ui_features/settings/settings_page.dart';

/// Run the real shell and settings with no accounts or persistent preferences.
void main() {
  final cycles =
      int.tryParse(Platform.environment['RESON_WINDOW_CYCLES'] ?? '') ?? 0;
  if (cycles > 0 && !nativeWindowsEnabled) {
    throw UnsupportedError(
      'Use Flutter main with FLUTTER_WINDOWING=true and --dart-define=RESON_EXPERIMENTAL_WINDOWS=true.',
    );
  }
  WidgetsFlutterBinding.ensureInitialized();
  installVault();
  installGlobalDatabase(GlobalDatabase(NativeDatabase.memory()));
  installAccountHub(AccountHub(protocols: []));
  runApp(
    const ProviderScope(
      child: App(hasAccounts: true, hasEnabledAccounts: true),
    ),
  );
  if (cycles == 0) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      appNavigatorKey.currentState!.overlay!.insert(
        OverlayEntry(builder: (_) => const _LocalComposer()),
      );
    });
  } else {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await _exercise(cycles);
        exit(0);
      } catch (error, stack) {
        stderr.writeln('$error\n$stack');
        exit(1);
      }
    });
  }
}

Future<void> _exercise(int cycles) async {
  final binding = WidgetsBinding.instance;
  await binding.waitUntilFirstFrameRasterized;
  final dwell = Duration(
    milliseconds: int.parse(
      Platform.environment['RESON_WINDOW_DWELL_MS'] ?? '150',
    ),
  );
  final navigator = appNavigatorKey.currentState!;
  if (!navigator.mounted) throw StateError('Main navigator is not mounted');
  final initial = binding.platformDispatcher.views.single;
  final providers = ProviderScope.containerOf(navigator.context, listen: false);
  for (var i = 1; i <= cycles; i++) {
    final actions = AppNavigator(navigator);
    actions.openSettings();
    await binding.endOfFrame;
    await binding.endOfFrame;
    // A native view may still be waiting for its first raster/composite
    // after Dart has built the frame. A zero dwell exercises early close.
    await Future<void>.delayed(dwell);
    final view = binding.platformDispatcher.views.singleWhere(
      (v) => v != initial,
    );
    actions.openSettings();
    await binding.endOfFrame;
    final pages = <Element>[];
    void visit(Element element) {
      if (element.widget is SettingsPage) pages.add(element);
      element.visitChildren(visit);
    }

    binding.rootElement!.visitChildren(visit);
    final page = pages.single;
    if (View.of(page) != view ||
        ProviderScope.containerOf(page, listen: false) != providers ||
        binding.platformDispatcher.views.length != 2) {
      throw StateError('Settings did not reuse its view and shared container');
    }
    DesktopWindows.close(page);
    await binding.endOfFrame;
    await binding.endOfFrame;
    if (binding.platformDispatcher.views.single != initial ||
        navigator != appNavigatorKey.currentState) {
      throw StateError('Main view or navigator changed');
    }
    if (i == 1 || i % 25 == 0 || i == cycles) {
      stdout.writeln(
        'cycles=$i rssMiB=${ProcessInfo.currentRss ~/ (1024 * 1024)}',
      );
    }
  }
}

/// Interactive probe only. A local echo exercises the real keyboard,
/// focus and send controls without creating a protocol session.
class _LocalComposer extends ConsumerStatefulWidget {
  const _LocalComposer();

  @override
  ConsumerState<_LocalComposer> createState() => _LocalComposerState();
}

class _LocalComposerState extends ConsumerState<_LocalComposer> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  String _last = '';

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(homeTabIndexProvider) != 0) return const SizedBox.shrink();
    return Positioned(
      bottom: 12,
      left: 370,
      right: 16,
      child: Material(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Local echo  ·  $_last'),
            ChatInputBar(
              desktop: true,
              controller: _text,
              focusNode: _focus,
              onChanged: (_) {},
              onSend: () {
                setState(() => _last = _text.text);
                _text.clear();
                stdout.writeln('Local echo delivered');
              },
              onAttach: (_) {},
              onVoice: (_) async {},
              onStickers: () {},
              stickersOpen: false,
              attachEnabled: false,
            ),
          ],
        ),
      ),
    );
  }
}
