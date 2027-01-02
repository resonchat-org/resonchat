// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/locale_controller.dart';
import 'package:resonchat/logging/dev_log.dart';
import 'package:resonchat/logging/dev_log_prefs.dart';
import 'package:resonchat/logging/log_line.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/net/socks5_config.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/platform/chat_shortcuts.dart';
import 'package:resonchat/platform/system_color_emoji_font.dart';
import 'package:resonchat/platform/wayland_ime.dart';
import 'package:resonchat/platform/web_instance_stub.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/web_instance.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/envelope_store_io.dart'
    if (dart.library.js_interop) 'package:resonchat/security/envelope_store_web.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/state/app_wiring.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/security_defaults.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/navigation/routes.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/accent_theme.dart';
import 'package:resonchat/ui_core/theme/glass_surface.dart';
import 'package:resonchat/ui_core/theme/text_scale.dart';
import 'package:resonchat/ui_core/windows/desktop_title_bar.dart';
import 'package:resonchat/ui_core/windows/settings_window.dart';
import 'package:resonchat/ui_features/app_lock/password_form.dart';
import 'package:resonchat/ui_features/calls/call_ui.dart';
import 'package:resonchat/ui_features/chat/emoji/emoji_data.dart';
import 'package:resonchat/ui_features/disguise/disguise_2048_page.dart';
import 'package:resonchat/ui_features/home/shell_chrome.dart';
import 'package:resonchat/ui_features/settings/automation_page.dart';

/// Root navigator — used to remap `/chat` ↔ column pane across resizes.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

void main() {
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(['Unicode Emoji'], unicodeLicense);
    yield const LicenseEntryWithLineBreaks(['Kaomojikan'], kaomojiLicense);
    yield LicenseEntryWithLineBreaks(const [
      'ResonChat native libraries',
    ], await rootBundle.loadString('assets/licenses/native.txt'));
  });
  WidgetsFlutterBinding.ensureInitialized();
  installVault();

  if (kDebugMode) {
    Logger.root.level = Level.ALL;
    Logger.root.onRecord.listen((record) {
      if (sensitiveCallData(record.message)) return;
      developer.log(
        record.message,
        name: record.loggerName,
        level: record.level.value,
        time: record.time,
        stackTrace: record.stackTrace,
      );
    });
  }

  // `runApp` happens exactly once, from [StartupGate]: booting can fail, and a
  // failure needs somewhere to land that is not an unhandled exception.
  runApp(const StartupGate());
}

/// What a successful [bootApp] hands to the UI.
class StartupResult {
  const StartupResult({
    required this.hasAccounts,
    required this.hasEnabledAccounts,
    this.launchChatKey,
  });

  final bool hasAccounts;

  /// False when every stored account is disabled — open manage-accounts,
  /// not the chat shell (no primary session).
  final bool hasEnabledAccounts;

  final String? launchChatKey;
}

/// Everything that has to happen before the first frame.
///
/// Separate from [main] so [StartupGate] can report a failure and try again.
/// These steps open the on-disk databases, and opening one refuses to proceed
/// unencrypted rather than quietly falling back to plaintext (see
/// `openAccountDatabase`). Before this split, a refusal — or an unreadable keystore,
/// or a build without SQLCipher — surfaced as an unhandled exception *before*
/// `runApp`: no window, no message, the reason only in logcat.
///
/// Public, and not inlined into [StartupGate], because it touches the platform
/// (path provider, keystore, notifications) and so cannot be run under
/// `flutter test`. Tests drive the gate with their own function instead.
Future<StartupResult> bootApp() async {
  // Linux: bind system Noto Color Emoji so emoji Text is not Symbola/B&W.
  // Other platforms keep emojiTextStyle's Apple/Segoe/Noto name list.
  await ensureSystemColorEmojiFont();

  // Global database first (SOCKS / locale), before any account session.
  final prefs = await openGlobalDatabase();
  await mediaStore.initialize();
  await AppLock.instance.load(prefs);
  _checkUnlocked();
  await ChatShortcuts.clearIfLocked();

  // Developer log mode, before the first session: the connect sequence and the
  // capability lookups are the part this file exists to capture.
  if (kDebugMode && devLog.supported && await loadDevLogEnabled(prefs)) {
    await devLog.start();
  }

  _checkUnlocked();
  appNetwork.resume();
  // Load the outbound route before constructing either protocol's clients.
  appNetwork.config = await prefs.preferencesDao.socks5Proxy();
  await refreshSecurityDefaults(prefs);
  final hub = AccountHub(
    protocols: [XmppProtocol(), MatrixProtocol()],
    cacheLimitMb: await prefs.preferencesDao.cacheLimitMb(),
  );
  installAccountHub(hub);
  _checkUnlocked();
  await hub.openSessions(strict: true);

  _checkUnlocked();
  AppNotifications.instance.onOpenChat = _openExternalChat;
  await AppNotifications.instance.ensureReady();
  final launchChatKey = AppLock.instance.enabled
      ? null
      : await AppNotifications.instance.launchChatKey();

  _checkUnlocked();
  await hub.connectAll();

  return StartupResult(
    hasAccounts: hub.hasAccounts,
    hasEnabledAccounts: hub.hasEnabledAccounts,
    launchChatKey: launchChatKey,
  );
}

void _checkUnlocked() {
  if (AppLock.instance.locked) throw StateError('Locked');
}

Future<void> _closeRuntime() async {
  appNetwork.suspend();
  AndroidKeepAlive.onWake = null;
  try {
    await Future.wait([
      closeAccountHub(),
      AppNotifications.instance.suspend(),
      if (AndroidKeepAlive.isSupported) AndroidKeepAlive.stop(),
      mediaStore.clearViewerFiles(),
      devLog.stop(),
    ]);
  } finally {
    appNetwork.config = Socks5ProxyConfig.disabled;
    imageCache.clear();
    imageCache.clearLiveImages();
    await closeGlobalDatabase();
  }
}

class _AnotherTab implements Exception {}

class StartupGate extends StatefulWidget {
  const StartupGate({super.key, this.boot = bootApp});

  /// Defaults to the real sequence; tests substitute one that fails on purpose.
  final Future<StartupResult> Function() boot;

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> with WidgetsBindingObserver {
  StartupResult? _booted;
  Object? _error;
  bool _running = true;
  bool _exiting = false;
  final _runtime = Lock();
  final _waylandIme = WaylandIme();
  bool get _productionBoot => widget.boot == bootApp;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_waylandIme.start());
    if (_productionBoot) {
      AppLock.instance.onClose = () => _runtime.synchronized(_closeRuntime);
      if (AndroidKeepAlive.isSupported) {
        AndroidKeepAlive.onExit = _exitFromNotification;
        AndroidKeepAlive.ensureWakeHandler();
      }
    }
    AppLock.instance.addListener(_onLockChanged);
    unawaited(_run());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      AppLock.instance.background();
    } else if (state == AppLifecycleState.resumed) {
      AppLock.instance.resume();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _waylandIme.dispose();
    if (_productionBoot) {
      AppLock.instance.onClose = null;
      AndroidKeepAlive.onExit = null;
    }
    AppLock.instance.removeListener(_onLockChanged);
    super.dispose();
  }

  Future<void> _exitFromNotification() async {
    // Remove account-dependent views before closing their databases. Do not
    // wait for a frame: the engine can be paused behind the notification shade.
    setState(() => _exiting = true);
    await _runtime.synchronized(() async {
      try {
        if (!AppLock.instance.locked) {
          await expireOldMessagesAcrossAccounts(atShutdown: true);
        }
      } finally {
        await _closeRuntime();
      }
    });
  }

  void _onLockChanged() {
    if (mounted && AppLock.instance.locked && !AppLock.instance.pendingLock) {
      appNetwork.suspend();
      setState(() => _booted = null);
    }
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _error = null;
      _booted = null;
    });
    try {
      final booted = await _runtime.synchronized(() async {
        if (_productionBoot && !await acquireInstance()) throw _AnotherTab();
        await AppLock.instance.prepare();
        if (AppLock.instance.locked) {
          if (_productionBoot) {
            await _closeRuntime();
            await ChatShortcuts.clearIfLocked();
          }
          return null;
        }
        if (!_productionBoot) return widget.boot();
        try {
          return await widget.boot();
        } catch (_) {
          await _closeRuntime();
          rethrow;
        }
      });
      if (!mounted || AppLock.instance.locked) return;
      setState(() {
        _booted = booted;
        _running = false;
      });
    } catch (error, stack) {
      Logger('main').severe('startup failed', error, stack);
      if (!mounted) return;
      setState(() {
        _error = error;
        _running = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_exiting) return const SizedBox.shrink();
    if (AppLock.instance.locked && !AppLock.instance.pendingLock) {
      return _StartupShell(
        child: AppLock.instance.method == LockMethod.pin
            ? Disguise2048Page(onUnlocked: _run)
            : PasswordLockPage(onUnlocked: _run),
      );
    }

    final booted = _booted;
    if (booted != null) {
      return ListenableBuilder(
        listenable: AppLock.instance,
        builder: (_, child) => Visibility(
          visible: !AppLock.instance.locked,
          maintainState: true,
          child: child!,
        ),
        child: ProviderScope(
          child: App(
            hasAccounts: booted.hasAccounts,
            hasEnabledAccounts: booted.hasEnabledAccounts,
            initialChatKey: booted.launchChatKey,
          ),
        ),
      );
    }

    // Still booting: spinner only (no "could not start" title — that page is
    // for failures, and would flash before 2048 when disguise turns on).
    if (_running) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Color(0xFFFAF8EF),
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    return _StartupShell(
      child: _StartupStatusBody(error: _error, onRetry: _run),
    );
  }
}

/// Minimal MaterialApp for unlocking and startup status.
class _StartupShell extends StatelessWidget {
  const _StartupShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(),
      darkTheme: ThemeData(brightness: Brightness.dark),
      themeMode: ThemeMode.system,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      builder: AppLayout.isNativeDesktop
          ? (context, content) =>
                DesktopTitleBar(child: content ?? const SizedBox.shrink())
          : null,
      home: child,
    );
  }
}

/// Failure body after boot threw (hosted by [_StartupShell]).
class _StartupStatusBody extends StatelessWidget {
  const _StartupStatusBody({required this.error, required this.onRetry});

  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lock_outline, size: 40),
                const SizedBox(height: 16),
                Text(
                  l10n.startupFailedTitle,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 16),
                if (error is _AnotherTab)
                  Text(l10n.startupAnotherTab)
                else ...[
                  Text(l10n.startupFailedBody),
                  const SizedBox(height: 12),
                  Text(kIsWeb ? l10n.startupWebHint : l10n.startupFailedHint),
                ],
                const SizedBox(height: 20),
                FilledButton(onPressed: onRetry, child: Text(l10n.retry)),
                if (error != null && error is! _AnotherTab) ...[
                  const SizedBox(height: 28),
                  Text(
                    l10n.startupFailedDetails,
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 6),
                  SelectableText('$error', style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void _openExternalChat(String chatKey) {
  final nav = appNavigatorKey.currentState;
  if (nav == null) return;
  final ref = ChatRef.tryParse(chatKey);
  if (ref == null) return;
  openChat(nav.context, ref.key);
}

/// Initial route for a fresh install, returning user or disabled-account state.
String initialAppRoute({
  required bool hasAccounts,
  required bool hasEnabledAccounts,
}) => !hasAccounts ? '/welcome' : (hasEnabledAccounts ? '/chats' : '/accounts');

/// Builds the application shell and routes the initial account or notification
/// target.
class App extends ConsumerStatefulWidget {
  const App({
    super.key,
    required this.hasAccounts,
    required this.hasEnabledAccounts,
    this.initialChatKey,
  });

  final bool hasAccounts;
  final bool hasEnabledAccounts;

  /// Chat opened because the process was launched from a shade tap.
  final String? initialChatKey;

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  final shellChrome = ShellChrome();
  ChatShortcuts? _shortcuts;

  @override
  void dispose() {
    _shortcuts?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (ChatShortcuts.supported) {
      final shortcuts = ChatShortcuts((key) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !AppLock.instance.enabled) _openExternalChat(key);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      });
      _shortcuts = shortcuts;
      ref.listenManual(chatsProvider, (_, next) {
        if (next.asData case final data?) shortcuts.update(data.value);
      }, fireImmediately: true);
    }
    final key = widget.initialChatKey;
    if (key != null && widget.hasEnabledAccounts && !AppLock.instance.locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _openExternalChat(key);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final localeOverride = ref.watch(localeOverrideProvider);
    final accent = ref.watch(accentPreferenceProvider);
    final themeMode = ref.watch(themeModeProvider);
    final platformAccent = ref.watch(systemAccentColorProvider).value;
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        return MaterialApp(
          navigatorKey: appNavigatorKey,
          onGenerateTitle: (context) => context.l10n.appName,
          debugShowCheckedModeBanner: false,
          theme: themeForAccent(
            preference: accent,
            brightness: Brightness.light,
            dynamicScheme: lightDynamic,
            platformAccent: platformAccent,
          ),
          darkTheme: themeForAccent(
            preference: accent,
            brightness: Brightness.dark,
            dynamicScheme: darkDynamic,
            platformAccent: platformAccent,
          ),
          themeMode: themeMode,
          locale: localeOverride,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          localeResolutionCallback: (device, _) =>
              localeOverride ?? resolveAppLocale(device),
          navigatorObservers: [shellChrome],
          builder: (context, child) {
            final navigator = child ?? const SizedBox.shrink();
            final wired = AppWiring(
              child: ShellOverlay(
                child: CallLayer(
                  child: ScheduleReminder(
                    navigatorKey: appNavigatorKey,
                    child: ShellFrame(
                      chrome: shellChrome,
                      navigatorKey: appNavigatorKey,
                      child: navigator,
                    ),
                  ),
                ),
              ),
            );
            final glazed = GlassHost(child: wired);
            return AppTextScale(
              child: !AppLayout.isNativeDesktop
                  ? glazed
                  : DesktopTitleBar(
                      child: nativeWindowsEnabled
                          ? SettingsWindowHost(child: glazed)
                          : glazed,
                    ),
            );
          },
          initialRoute: initialAppRoute(
            hasAccounts: widget.hasAccounts,
            hasEnabledAccounts: widget.hasEnabledAccounts,
          ),
          onGenerateRoute: buildAppRoute,
        );
      },
    );
  }
}
