// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/navigation/routes.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/windows/settings_window.dart';

const _searchSize = Size(760, 600);
const _profileSize = Size(760, 620);

enum DesktopTask {
  archive(Icons.inventory_2_outlined, _profileSize),
  matrixSettings(Icons.settings_outlined, _profileSize),
  blocked(Icons.block, _profileSize),
  verification(Icons.verified_user_outlined, _profileSize),
  spaces(Icons.hub_outlined, _profileSize),
  register(Icons.person_add_alt, _profileSize),
  viewer(Icons.image_outlined, Size(960, 720)),
  media(Icons.photo_library_outlined, _profileSize),
  scan(Icons.qr_code_scanner, _profileSize),
  groups(Icons.groups_outlined, _profileSize),
  roomConfig(Icons.settings_outlined, _profileSize),
  outcasts(Icons.block, _profileSize),
  polls(Icons.poll_outlined, _profileSize),
  security(Icons.fingerprint, _profileSize),
  addAccount(Icons.person_add_alt_1, Size(520, 620)),
  publicDirectory(Icons.travel_explore_outlined, _searchSize),
  channelDiscovery(Icons.travel_explore_outlined, _searchSize),
  contactSearch(Icons.person_search_outlined, _searchSize),
  accountProfile(Icons.manage_accounts_outlined, _profileSize),
  contactProfile(Icons.person_outline, _profileSize),
  roomProfile(Icons.groups_outlined, _profileSize),
  search(Icons.search, _searchSize),
  settings(Icons.settings_outlined, Size(820, 600)),
  automation(Icons.schedule, Size(660, 510)),
  pending(Icons.person_add_alt, Size(600, 510));

  const DesktopTask(this.icon, this.size);
  final IconData icon;
  final Size size;

  String title(AppLocalizations l) => switch (this) {
    archive => l.archivedConversations,
    matrixSettings => l.matrixSettings,
    blocked => l.blockedContacts,
    verification => l.matrixVerifications,
    spaces => l.matrixSpaces,
    register => l.createAccount,
    viewer => l.media,
    media => l.sharedMedia,
    scan => l.scanQrCode,
    groups => l.groupsAndChannels,
    roomConfig => l.roomSettings,
    outcasts => l.roomOutcasts,
    polls => l.pollList,
    security => l.encryptionDetails,
    addAccount => l.addAccount,
    publicDirectory => l.publicDirectory,
    channelDiscovery => l.discoverChannels,
    contactSearch => l.searchContacts,
    accountProfile => l.editProfile,
    contactProfile => l.contactDetails,
    roomProfile => l.roomSettingsInfo,
    search => l.searchMessages,
    settings => l.settings,
    automation => l.automatedSending,
    pending => l.pendingRequests,
  };
}

/// Both hosts put this scope above the task navigator. Pages never need to
/// know whether the title bar belongs to Flutter or the operating system.
class _TaskScope extends InheritedWidget {
  const _TaskScope({required this.close, required super.child});
  final ValueChanged<Object?> close;

  @override
  bool updateShouldNotify(_TaskScope oldWidget) => oldWidget.close != close;
}

class _Window {
  _Window(this.task, this.content);
  final DesktopTask task;
  final WidgetBuilder content;
  final closed = Completer<void>();
  Object? result;
  final navigator = GlobalKey<NavigatorState>();
}

class DesktopWindows extends StatefulWidget {
  const DesktopWindows({
    super.key,
    required this.child,
    this.workspaceModal = false,
    this.workspaceKey,
  });
  final bool workspaceModal;
  final GlobalKey<NavigatorState>? workspaceKey;
  final Widget child;

  static DesktopWindowsState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<DesktopWindowsState>();

  static bool containsTask(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_TaskScope>() != null;

  static bool isTaskRoot(BuildContext context) =>
      containsTask(context) && ModalRoute.of(context)?.isFirst == true;

  /// A task can be a mobile route or the first page of a desktop task.
  static void finish<T>(BuildContext context, [T? result]) {
    if (!isTaskRoot(context)) {
      Navigator.of(context).pop<T>(result);
      return;
    }
    close(context, result);
  }

  static void close(BuildContext context, [Object? result]) =>
      context.getInheritedWidgetOfExactType<_TaskScope>()!.close(result);

  @override
  DesktopWindowsState createState() => DesktopWindowsState();
}

class DesktopWindowsState extends State<DesktopWindows> {
  final _windows = <_Window>[];
  FocusNode? _previousFocus;
  NavigatorState? get workspaceNavigator => widget.workspaceKey?.currentState;

  /// Reopening a task shares its state and its completion on either backend.
  Future<void> showTask(DesktopTask task, WidgetBuilder content) {
    final existing = _windows.where((w) => w.task == task).firstOrNull;
    if (existing != null) return existing.closed.future;
    if (task == DesktopTask.settings) {
      final native = SettingsWindowHost.open(
        context,
        task.title,
        content,
        (child, close) => DesktopWindows(
          child: _TaskScope(close: (_) => close(), child: child),
        ),
      );
      if (native != null) return native;
    }
    return _present(_Window(task, content));
  }

  Future<T?> showTaskForResult<T>(
    DesktopTask task,
    WidgetBuilder content,
  ) async {
    // A space can open a child space or navigate to its parent.
    if (task != DesktopTask.spaces && _windows.any((w) => w.task == task)) {
      return null;
    }
    final window = _Window(task, content);
    await _present(window);
    return window.result as T?;
  }

  Future<void> _present(_Window window) {
    if (_windows.isEmpty) _previousFocus = FocusManager.instance.primaryFocus;
    setState(() => _windows.add(window));
    return window.closed.future;
  }

  bool revealWorkspace(NavigatorState source) {
    if (!DesktopWindows.containsTask(source.context)) return false;
    setState(_closeAll);
    _restoreFocus();
    return true;
  }

  void _close(_Window window) {
    if (_windows.lastOrNull != window) return;
    setState(() => _windows.removeLast());
    window.closed.complete();
    _restoreFocus();
  }

  @override
  void didUpdateWidget(DesktopWindows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspaceModal && !widget.workspaceModal) _restoreFocus();
  }

  // Offstage preserves page state, but ExcludeFocus releases keyboard focus.
  // Wait until the parent is visible again before restoring keyboard navigation.
  void _restoreFocus() {
    final parent = _windows.lastOrNull;
    if (parent == null && _previousFocus == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.workspaceModal && _windows.lastOrNull == parent) {
        if (parent != null) {
          parent.navigator.currentState?.focusNode.requestFocus();
        } else {
          final focus = _previousFocus;
          _previousFocus = null;
          if (focus?.context?.mounted == true && focus!.canRequestFocus) {
            focus.requestFocus();
          }
        }
      }
    });
  }

  void _closeAll() {
    while (_windows.isNotEmpty) {
      _windows.removeLast().closed.complete();
    }
  }

  @override
  void dispose() {
    _closeAll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.workspaceModal ? null : _windows.lastOrNull;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Chat visibility and read receipts follow TickerMode as well as the
        // active route. A task is outside the workspace Navigator.
        TickerMode(
          enabled: active == null,
          child: ExcludeFocus(excluding: active != null, child: widget.child),
        ),
        for (final window in _windows)
          Offstage(
            key: ObjectKey(window),
            offstage: active != window,
            child: ExcludeFocus(
              excluding: active != window,
              child: TickerMode(
                enabled: active == window,
                child: _TaskDialog(window, () => _close(window)),
              ),
            ),
          ),
      ],
    );
  }
}

class _TaskDialog extends StatefulWidget {
  const _TaskDialog(this.window, this.close);
  final _Window window;
  final VoidCallback close;

  @override
  State<_TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends State<_TaskDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: kMotionFast,
  );
  bool _closing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = motionDuration(context, kMotionFast);
    if (_controller.isDismissed && !_closing) {
      if (_controller.duration == Duration.zero) {
        _controller.value = 1;
      } else {
        _controller.forward();
      }
    }
  }

  void _dismiss() {
    if (_closing) return;
    _closing = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      widget.close();
      return;
    }
    _controller.reverse().whenComplete(() {
      if (mounted) widget.close();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        FadeTransition(
          opacity: _controller,
          child: ModalBarrier(
            color: Colors.black45,
            semanticsLabel: MaterialLocalizations.of(context)
                .modalBarrierDismissLabel,
            onDismiss: () async {
              // Give local confirmations and subpages the first chance to pop.
              final nav = widget.window.navigator.currentState;
              if (nav != null && await nav.maybePop()) return;
              if (mounted) _dismiss();
            },
          ),
        ),
        FadeScaleTransition(
          animation: _controller,
          child: Dialog(
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(28)),
            ),
            insetPadding: const EdgeInsets.all(16),
            clipBehavior: Clip.antiAlias,
            constraints: BoxConstraints.tight(widget.window.task.size),
            child: _TaskScope(
              close: (result) {
                widget.window.result = result;
                _dismiss();
              },
              child: FocusScope(
                autofocus: true,
                child: Column(
                  children: [
                    _titleBar(context),
                    Expanded(child: LayoutBuilder(builder: _content)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _titleBar(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      height: 40,
      child: Material(
        color: scheme.surfaceBright,
        child: Padding(
          // Keep the close button clear of the rounded dialog corner.
          padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 8, 0),
          child: Row(
            children: [
              Icon(widget.window.task.icon, size: 16, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.window.task.title(context.l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: context.l10n.close,
                icon: const Icon(Icons.close, size: 16),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  minimumSize: const Size(30, 28),
                  fixedSize: const Size(30, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: scheme.onSurfaceVariant,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: _dismiss,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, BoxConstraints constraints) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(size: constraints.biggest),
      child: ScaffoldMessenger(
        child: HeroControllerScope.none(
          child: Navigator(
            key: widget.window.navigator,
            onGenerateRoute: (route) => route.name == Navigator.defaultRouteName
                ? MaterialPageRoute<void>(
                    settings: route,
                    builder: widget.window.content,
                  )
                : buildAppRoute(route),
          ),
        ),
      ),
    );
  }
}
