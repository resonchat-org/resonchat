// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

typedef NoticeAction = ({String label, VoidCallback onPressed});

enum _Kind { info, success, warning, error }

/// Marks the window overlay above its nested navigators and split panes.
class AppNoticeScope extends InheritedWidget {
  const AppNoticeScope({super.key, required super.child});

  @override
  bool updateShouldNotify(AppNoticeScope oldWidget) => false;
}

/// Desktop feedback stays in the pane that started the operation. Keeping
/// the target in the layout lets it follow a divider without measuring it.
class NoticePane extends StatefulWidget {
  const NoticePane({super.key, required this.child}) : _hasOutlet = false;

  /// Place one [NoticeOutlet] inside the page body, below its own toolbar.
  const NoticePane.withOutlet({super.key, required this.child})
    : _hasOutlet = true;

  final bool _hasOutlet;
  final Widget child;

  @override
  State<NoticePane> createState() => _NoticePaneState();
}

class _NoticePaneState extends State<NoticePane> {
  final content = ValueNotifier<Widget?>(null);
  _NoticeHost? host;

  @override
  void dispose() {
    host?._detach(this);
    content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget._hasOutlet
      ? widget.child
      : Stack(
          fit: StackFit.expand,
          children: [widget.child, const NoticeOutlet()],
        );
}

/// Render feedback here even for actions started above the page body.
class NoticeOutlet extends StatelessWidget {
  const NoticeOutlet({super.key});

  @override
  Widget build(BuildContext context) {
    final pane = context.findAncestorStateOfType<_NoticePaneState>()!;
    return ValueListenableBuilder(
      valueListenable: pane.content,
      builder: (_, notice, _) => notice ?? const SizedBox.shrink(),
    );
  }
}

/// A captured handle can finish an operation after its dialog has popped.
class AppNotice {
  AppNotice._(this._host, [this._pane, this._toolbarHeight = 0]);
  static final _notices = Expando<AppNotice>();
  final _NoticeHost _host;
  final _NoticePaneState? _pane;
  final double _toolbarHeight;

  static AppNotice of(BuildContext context) {
    final scope = context
        .getElementForInheritedWidgetOfExactType<AppNoticeScope>();
    final overlay = Overlay.of(scope ?? context, rootOverlay: scope == null);
    final window = _notices[overlay] ??= AppNotice._(_NoticeHost(overlay));
    if (!AppLayout.isDesktop) return window;
    final pane = context.findAncestorStateOfType<_NoticePaneState>();
    // A window-wide notice has no reason to clear a sibling pane's search bar.
    final bar = Scaffold.maybeOf(context)?.widget.appBar;
    final height = bar == null
        ? 0.0
        : AppBar.preferredHeightFor(context, bar.preferredSize);
    return pane == null && height == 0
        ? window
        : AppNotice._(window._host, pane, height);
  }

  void dismiss(Object key) => _host.dismiss(key);

  void info(String message, {NoticeAction? action, Object? key}) =>
      _host.show(this, _Kind.info, message, action: action, key: key);

  void success(String message, {NoticeAction? action}) =>
      _host.show(this, _Kind.success, message, action: action);

  void warning(String message, {NoticeAction? action}) =>
      _host.show(this, _Kind.warning, message, action: action);

  /// The returned callback dismisses only this occurrence. A form can drop
  /// its retry action when it closes without clearing a newer error.
  VoidCallback error(String message, {String? details, VoidCallback? retry}) =>
      _host.show(this, _Kind.error, message, details: details, retry: retry);
}

/// Only one notice is active per window, even when the target pane changes.
class _NoticeHost {
  _NoticeHost(this._overlay);
  final OverlayState _overlay;
  _NoticePaneState? _pane;
  OverlayEntry? _entry;
  Widget? _content;
  int _revision = 0;
  Object? _key;

  /// Clear a reminder only if it is still the current notice.
  void dismiss(Object key) {
    if (_key == key) _dismiss();
  }

  // A page can withdraw its retry action during update or disposal while
  // the transcript outlet is in a different branch of the widget tree.
  void _update(int revision, VoidCallback change) {
    void apply() {
      if (revision == _revision) change();
    }

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  void _dismiss() {
    _key = null;
    _update(++_revision, _clearTarget);
  }

  void _detach(_NoticePaneState pane) {
    if (_pane != pane) return;
    _pane = null;
    _content = null;
  }

  void _clearTarget() {
    final pane = _pane;
    _pane = null;
    if (pane != null && pane.mounted) {
      pane.host = null;
      pane.content.value = null;
    }
    _content = null;
    final entry = _entry;
    _entry = null;
    if (entry == null || !_overlay.mounted) return;
    entry.remove();
    entry.dispose();
  }

  VoidCallback show(
    AppNotice origin,
    _Kind kind,
    String message, {
    String? details,
    VoidCallback? retry,
    NoticeAction? action,
    Object? key,
  }) {
    if (!_overlay.mounted || message.trim().isEmpty) return () {};
    _key = key;
    final revision = ++_revision;
    void dismiss() {
      if (revision == _revision) _dismiss();
    }

    void display() {
      if (!_overlay.mounted) return;
      final pane = origin._pane;
      final target = pane != null && pane.mounted ? pane : null;
      if (_pane != target) _clearTarget();
      _pane = target;
      _content = _NoticeBanner(
        key: ValueKey((kind, message, details, action?.label)),
        toolbarHeight: pane == target ? origin._toolbarHeight : 0,
        inBody: target?.widget._hasOutlet ?? false,
        kind: kind,
        action: action,
        message: message,
        details: details,
        retry: retry,
        dismiss: dismiss,
      );
      if (target != null) {
        target.host = this;
        target.content.value = _content;
      } else if (_entry case final entry?) {
        entry.markNeedsBuild();
      } else {
        final entry = OverlayEntry(
          builder: (_) => _content ?? const SizedBox.shrink(),
        );
        _entry = entry;
        _overlay.insert(entry);
      }
    }

    _update(revision, display);
    return dismiss;
  }
}

class _NoticeBanner extends StatefulWidget {
  const _NoticeBanner({
    required super.key,
    required this.inBody,
    required this.toolbarHeight,
    required this.kind,
    required this.action,
    required this.message,
    required this.details,
    required this.retry,
    required this.dismiss,
  });
  final bool inBody;
  final double toolbarHeight;
  final _Kind kind;
  final NoticeAction? action;
  final String message;
  final String? details;
  final VoidCallback? retry;
  final VoidCallback dismiss;

  @override
  State<_NoticeBanner> createState() => _NoticeBannerState();
}

class _NoticeBannerState extends State<_NoticeBanner> {
  Timer? _timer;
  bool _hover = false;
  bool _focus = false;
  bool _expanded = false;
  bool _accessible = false;

  void _schedule() {
    _timer?.cancel();
    if (_hover || _focus || _expanded || _accessible) return;
    final needsTime =
        widget.action != null ||
        widget.retry != null ||
        widget.details != null ||
        widget.message.length > 100;
    final seconds = switch (widget.kind) {
      _Kind.info || _Kind.success => 4,
      _Kind.warning || _Kind.error => 6,
    };
    _timer = Timer(Duration(seconds: needsTime ? 9 : seconds), widget.dismiss);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _accessible = MediaQuery.accessibleNavigationOf(context);
    _schedule();
  }

  @override
  void didUpdateWidget(_NoticeBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Refresh the same notice in place without replaying its entrance.
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The shell excludes the caption. Chat outlets already exclude the header.
    final desktop = AppLayout.isDesktop;
    final inset = !desktop && AppLayout.of(context).split
        ? AppDimens.workspaceInsets.top
        : 0.0;
    final top = widget.inBody
        ? 0.0
        : desktop
        ? widget.toolbarHeight
        : inset +
              math.max(
                Theme.of(context).appBarTheme.toolbarHeight ?? kToolbarHeight,
                AppDimens.chatToolbarHeight(context),
              );
    return SafeArea(
      top: !widget.inBody,
      left: false,
      right: false,
      child: Padding(
        padding: EdgeInsets.only(
          top: top,
          bottom: widget.inBody ? 0 : MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ClipRect(
          child: Padding(
            padding: desktop
                ? const EdgeInsets.fromLTRB(16, AppDimens.bannerTopGap, 16, 8)
                : EdgeInsets.zero,
            child: LayoutBuilder(
              builder: (context, constraints) => Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: desktop ? 600 : constraints.maxWidth,
                    maxHeight: constraints.maxHeight * .48,
                  ),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: motionDuration(context, kMotionFast),
                    curve: kMotionFastCurve,
                    builder: (_, value, child) => FractionalTranslation(
                      translation: Offset(0, value - 1),
                      child: child,
                    ),
                    child: _banner(context),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _banner(BuildContext context) {
    final desktop = AppLayout.isDesktop;
    final scheme = Theme.of(context).colorScheme;
    final (icon, colors) = switch (widget.kind) {
      _Kind.info => (Icons.info_outline, NoticeColors.info),
      _Kind.success => (Icons.check_circle_outline, NoticeColors.success),
      _Kind.warning => (Icons.warning_amber_rounded, NoticeColors.warning),
      _Kind.error => (Icons.error_outline, NoticeColors.error),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: MouseRegion(
        onEnter: (_) {
          _hover = true;
          _schedule();
        },
        onExit: (_) {
          _hover = false;
          _schedule();
        },
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (focused) {
            _focus = focused;
            _schedule();
          },
          child: Material(
            color: scheme.inverseSurface,
            surfaceTintColor: Colors.transparent,
            borderRadius: desktop
                ? BorderRadius.circular(AppDimens.menuRadius)
                : null,
            elevation: desktop ? 6 : 0,
            clipBehavior: desktop ? Clip.antiAlias : Clip.none,
            child: SafeArea(
              top: false,
              bottom: false,
              child: Row(
                children: [
                  SizedBox(width: desktop ? 12 : 16),
                  Icon(
                    icon,
                    size: desktop ? 18 : 22,
                    color: scheme.brightness == Brightness.light
                        ? colors.light
                        : colors.dark,
                  ),
                  SizedBox(width: desktop ? 8 : 12),
                  Expanded(child: _body(context, scheme)),
                  IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .closeButtonTooltip,
                    onPressed: widget.dismiss,
                    color: scheme.onInverseSurface,
                    style: desktop
                        ? IconButton.styleFrom(
                            minimumSize: const Size.square(36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                          )
                        : null,
                    icon: Icon(Icons.close, size: desktop ? 16 : 20),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, ColorScheme scheme) {
    final desktop = AppLayout.isDesktop;
    final theme = Theme.of(context);
    final details = widget.details;
    final retry = widget.retry;
    final action =
        widget.action ??
        (retry == null ? null : (label: context.l10n.retry, onPressed: retry));
    final copy = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.message,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onInverseSurface,
          ),
        ),
        if (_expanded && details != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              details,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onInverseSurface.withValues(alpha: 0.78),
              ),
            ),
          ),
      ],
    );
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: scheme.inversePrimary,
      minimumSize: desktop ? const Size(40, 32) : null,
      tapTargetSize: desktop ? MaterialTapTargetSize.shrinkWrap : null,
    );
    final actions = [
      if (!_expanded && details != null)
        TextButton(
          style: buttonStyle,
          onPressed: () {
            setState(() => _expanded = true);
            _schedule();
          },
          child: Text(context.l10n.details),
        ),
      if (action != null)
        TextButton(
          style: buttonStyle,
          onPressed: () {
            widget.dismiss();
            action.onPressed();
          },
          child: Text(action.label),
        ),
    ];
    return SingleChildScrollView(
      primary: false,
      padding: EdgeInsets.symmetric(vertical: desktop ? 2 : 4),
      child: LayoutBuilder(
        builder: (context, box) {
          final text = Padding(
            padding: EdgeInsets.symmetric(vertical: desktop ? 6 : 10),
            child: copy,
          );
          if (actions.isEmpty) return text;
          final buttons = Wrap(children: actions);
          if (box.maxWidth >= MediaQuery.textScalerOf(context).scale(14) * 30) {
            return Row(
              children: [
                Expanded(child: text),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .45),
                  child: buttons,
                ),
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [text, buttons],
          );
        },
      ),
    );
  }
}
