// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chats-list filter strip under the search field.
// Messages / Unread segments. Filters only change what the list shows.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

/// Which conversations the chats list should show.
enum ChatsListScope {
  /// Every non-archived conversation (default).
  messages,

  /// Only rows with unreadCount or unreadMentions > 0.
  unread,
}

/// Messages / Unread chips below the shared search row.
class ChatsFilterBar extends StatelessWidget {
  const ChatsFilterBar({
    super.key,
    required this.scope,
    required this.onScopeChanged,
  });

  final ChatsListScope scope;
  final ValueChanged<ChatsListScope> onScopeChanged;

  static const double _height = 32;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    // MD3 Expressive tonal segmented control.
    final track = scheme.surfaceContainerHighest.withValues(alpha: 0.65);
    final selectedFill = scheme.secondaryContainer;
    final selectedFg = scheme.onSecondaryContainer;
    final idleFg = scheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.chatsHorizontalPadding,
        0,
        AppDimens.chatsHorizontalPadding,
        8,
      ),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: _SlidingScopeControl(
          height: _height,
          track: track,
          selectedFill: selectedFill,
          selectedFg: selectedFg,
          idleFg: idleFg,
          scope: scope,
          messagesLabel: l10n.messages,
          unreadLabel: l10n.unread,
          onScopeChanged: onScopeChanged,
        ),
      ),
    );
  }
}

/// Messages / Unread with a sliding thumb (Material segmented style).
class _SlidingScopeControl extends StatefulWidget {
  const _SlidingScopeControl({
    required this.height,
    required this.track,
    required this.selectedFill,
    required this.selectedFg,
    required this.idleFg,
    required this.scope,
    required this.messagesLabel,
    required this.unreadLabel,
    required this.onScopeChanged,
  });

  final double height;
  final Color track;
  final Color selectedFill;
  final Color selectedFg;
  final Color idleFg;
  final ChatsListScope scope;
  final String messagesLabel;
  final String unreadLabel;
  final ValueChanged<ChatsListScope> onScopeChanged;

  @override
  State<_SlidingScopeControl> createState() => _SlidingScopeControlState();
}

class _SlidingScopeControlState extends State<_SlidingScopeControl> {
  final _keys = <GlobalKey>[GlobalKey(), GlobalKey()];
  List<double>? _widths;

  static const _pad = 2.0;
  static const _slide = kMotionBase;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(_measure);
  }

  @override
  void didUpdateWidget(covariant _SlidingScopeControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messagesLabel != widget.messagesLabel ||
        oldWidget.unreadLabel != widget.unreadLabel) {
      WidgetsBinding.instance.addPostFrameCallback(_measure);
    }
  }

  void _measure(Duration _) {
    if (!mounted) return;
    final next = <double>[];
    for (final key in _keys) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      next.add(box.size.width);
    }
    if (_widths == null ||
        _widths!.length != next.length ||
        !_listEq(_widths!, next)) {
      setState(() => _widths = next);
    }
  }

  static bool _listEq(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 0.5) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.scope == ChatsListScope.messages ? 0 : 1;
    final widths = _widths;
    final radius = widget.height / 2;

    // Inset the thumb inside the selected chip so the grey track shows as a
    // 2px gutter around the sliding pill.
    var thumbLeft = _pad;
    var thumbWidth = 0.0;
    if (widths != null) {
      for (var i = 0; i < index; i++) {
        thumbLeft += widths[i];
      }
      thumbWidth = (widths[index] - 2 * _pad).clamp(0.0, widths[index]);
    }

    // ClipRRect clips hit tests to the stadium — track corners that are only
    // in the bounding square do not hover.
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Material(
        color: widget.track,
        child: SizedBox(
          height: widget.height,
          child: Stack(
            children: [
              if (widths != null)
                AnimatedPositioned(
                  duration: _slide,
                  curve: kMotionBaseCurve,
                  left: thumbLeft,
                  top: _pad,
                  bottom: _pad,
                  width: thumbWidth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: widget.selectedFill,
                      borderRadius: BorderRadius.circular(radius - _pad),
                    ),
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ScopeHit(
                    key: _keys[0],
                    label: widget.messagesLabel,
                    selected: index == 0,
                    selectedFg: widget.selectedFg,
                    idleFg: widget.idleFg,
                    height: widget.height,
                    onTap: () => widget.onScopeChanged(ChatsListScope.messages),
                  ),
                  _ScopeHit(
                    key: _keys[1],
                    label: widget.unreadLabel,
                    selected: index == 1,
                    selectedFg: widget.selectedFg,
                    idleFg: widget.idleFg,
                    height: widget.height,
                    onTap: () => widget.onScopeChanged(ChatsListScope.unread),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Stadium-shaped ink only — corners of the track outside the chip do not
/// receive hover/splash from a rectangular Material.
class _ScopeHit extends StatelessWidget {
  const _ScopeHit({
    super.key,
    required this.label,
    required this.selected,
    required this.selectedFg,
    required this.idleFg,
    required this.height,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color selectedFg;
  final Color idleFg;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(height / 2),
    );
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              child: AnimatedDefaultTextStyle(
                duration: _SlidingScopeControlState._slide,
                curve: kMotionBaseCurve,
                style: context.appText.sectionHeader.copyWith(
                  color: selected ? selectedFg : idleFg,
                ),
                child: Text(label),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
