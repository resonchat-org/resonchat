// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The menu on a message: a card beside the bubble, not a sheet.
//
// Retract is offered on our own messages (XEP-0424) and, in a group, on
// other people's messages when we are a moderator and the room supports
// XEP-0425. Edit stays limited to our own messages.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/anchored_panel.dart';
import 'package:resonchat/ui_core/windows/context_menu.dart';
import 'package:resonchat/ui_core/windows/glass_surface.dart';
import 'package:resonchat/ui_features/chat/chat_preferences.dart';
import 'package:resonchat/ui_features/chat/emoji_picker_panel.dart';
import 'package:resonchat/ui_features/chat/reaction_recents.dart';

/// The actions available on one message.
class MessageActions {
  const MessageActions({
    required this.canReply,
    required this.canOnlyThisThread,
    this.startsThread = false,
    required this.canForward,
    required this.canReact,
    required this.canCopy,
    required this.canTranslate,
    required this.canSelect,
    required this.canEdit,
    required this.canRetract,
    this.canCopyLink = false,
    this.canReport = false,
    required this.canSaveFile,
    this.canSaveSticker = false,
    this.canAddStickerPack = false,
    required this.isPinned,
    this.canCopySelected = false,
    this.canForwardSelected = false,
    this.canRetractSelected = false,
    this.canPinSelected = false,
    this.canUnpinSelected = false,
    this.canClearSelection = false,
    this.canSelectUpTo = false,
  });

  /// Replies address a message by its origin-id, so they need an addressable
  /// one. A message from a client that published no stable id cannot be
  /// replied to by reference — offering it would produce a reply whose
  /// `> ` quote is the only link to its target.
  final bool canReply;

  /// Monocles "Show only this thread" — needs a non-empty thread id + feature.
  final bool canOnlyThisThread;
  final bool startsThread;

  /// XEP-0297 user forward: plaintext only (never ciphertext / decrypt-error).
  final bool canForward;

  /// Reactions work on anything we can see, including a message we could not
  /// decrypt — that is exactly when the sender most wants to hear that we read
  /// it. The target still needs a stable id, or the reaction has nothing to
  /// address.
  final bool canReact;

  final bool canCopy;

  /// External HTTP translation for translatable plaintext (not files / emoji).
  final bool canTranslate;

  /// Enter multi-select with this message as the first pick (addressable only).
  final bool canSelect;

  /// Only our own messages: an edit replaces content, and we cannot replace
  /// somebody else's.
  final bool canEdit;

  /// Our own messages (XEP-0424), or someone else's in a group we moderate
  /// (XEP-0425). The message still has to be addressable.
  final bool canRetract;
  final bool canCopyLink;
  final bool canReport;

  /// File / image message with a downloaded private cache copy (Copinc
  /// “Save file”). Hidden for plain text and for undownloaded attachments.
  final bool canSaveFile;

  /// Save this image into the account sticker collection.
  ///
  /// Only an image that is already on disk. Other files, and images that
  /// have not been downloaded, do not offer it.
  final bool canSaveSticker;

  /// A received sticker that names a pack; adds the pack to the sticker list.
  final bool canAddStickerPack;

  /// Whether this message is already pinned, so the entry can offer the
  /// opposite action rather than a verb that does the wrong thing.
  final bool isPinned;

  /// Bulk actions offered when the context menu targets the current selection.
  final bool canCopySelected;
  final bool canForwardSelected;
  final bool canRetractSelected;
  final bool canPinSelected;
  final bool canUnpinSelected;

  /// Dismiss the current multi-select action mode.
  final bool canClearSelection;

  /// Extend the current selection from the nearest selected row to this one.
  final bool canSelectUpTo;

  factory MessageActions.forSelection({
    bool canReply = false,
    required bool canCopy,
    required bool canForward,
    required bool canRetract,
    bool canPin = false,
    bool canUnpin = false,
    bool canClear = true,
  }) => MessageActions(
    canReply: canReply,
    canOnlyThisThread: false,
    canForward: false,
    canReact: false,
    canCopy: false,
    canTranslate: false,
    canSelect: false,
    canEdit: false,
    canRetract: false,
    canSaveFile: false,
    isPinned: false,
    canCopySelected: canCopy,
    canForwardSelected: canForward,
    canRetractSelected: canRetract,
    canPinSelected: canPin,
    canUnpinSelected: canUnpin,
    canClearSelection: canClear,
  );

  factory MessageActions.forSelectionTarget({
    required bool canSelectUpTo,
    bool canClear = false,
  }) => MessageActions(
    canReply: false,
    canOnlyThisThread: false,
    canForward: false,
    canReact: false,
    canCopy: false,
    canTranslate: false,
    canSelect: true,
    canEdit: false,
    canRetract: false,
    canSaveFile: false,
    isPinned: false,
    canSelectUpTo: canSelectUpTo,
    canClearSelection: canClear,
  );

  factory MessageActions.for_({
    required bool mine,
    required bool retracted,
    required bool decrypted,
    required bool addressable,
    required bool pinned,
    bool plaintext = false,
    bool matrix = false,
    bool canSaveFile = false,
    bool canSaveSticker = false,
    bool canAddStickerPack = false,
    bool canTranslate = false,
    bool moderate = false,
    bool groupchat = false,
    bool hasRoomStanzaId = true,
    bool canOnlyThisThread = false,
    bool startsThread = false,
    bool editable = true,
  }) {
    return MessageActions(
      canReply: !retracted && addressable,
      canOnlyThisThread: canOnlyThisThread,
      startsThread: startsThread,
      canForward:
          !retracted && decrypted && (plaintext || matrix && addressable),
      canCopyLink: matrix && addressable && !retracted,
      canReport: matrix && !mine && !retracted && addressable,
      canReact: !retracted && addressable,
      canCopy: decrypted && !retracted,
      canTranslate: canTranslate,
      canSelect: !retracted && addressable,
      canEdit: editable && mine && !retracted && decrypted,
      // Group messages are addressed by the room stanza-id. Offering retract
      // without that id sends the origin-id, which other clients cannot match.
      canRetract:
          !retracted &&
          addressable &&
          (moderate || (mine && (!groupchat || hasRoomStanzaId))),
      canSaveFile: !retracted && canSaveFile,
      canSaveSticker: !retracted && canSaveSticker,
      canAddStickerPack: !retracted && canAddStickerPack,
      isPinned: pinned,
    );
  }

  bool get isEmpty =>
      !canReply &&
      !canOnlyThisThread &&
      !canReact &&
      !canCopy &&
      !canTranslate &&
      !canSelect &&
      !canEdit &&
      !canForward &&
      !canCopyLink &&
      !canReport &&
      !canRetract &&
      !canSaveFile &&
      !canCopySelected &&
      !canForwardSelected &&
      !canRetractSelected &&
      !canPinSelected &&
      !canUnpinSelected &&
      !canClearSelection &&
      !canSelectUpTo &&
      !canSaveSticker &&
      !canAddStickerPack;
}

/// What the message menu returned: a command, or an emoji to toggle.
sealed class MessageMenuResult {
  const MessageMenuResult();
}

class MessageMenuAction extends MessageMenuResult {
  const MessageMenuAction(this.action);

  final MessageAction action;
}

class MessageMenuReaction extends MessageMenuResult {
  const MessageMenuReaction(this.emoji, {this.fromMore = false});

  final String emoji;

  /// True when the emoji came from the full palette rather than the front row.
  /// The caller promotes those into the front row so the next menu shows it.
  final bool fromMore;
}

/// A command picked from the message menu.
enum MessageAction {
  copyLink,
  details,
  reply,
  onlyThisThread,
  copy,
  copySelected,
  forwardSelected,
  retractSelected,
  pinSelected,
  unpinSelected,
  clearSelection,
  translate,
  select,
  selectUpTo,
  edit,
  forward,
  pin,
  report,
  retract,
  saveFile,
  saveSticker,
  addStickerPack,
}

/// One row in the menu.
class _MenuItem {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.action,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final MessageAction action;
  final bool danger;
}

VoidCallback? _dismissActiveMessageMenu;

/// Drops the open menu, if any (also used before opening another).
void dismissActiveMessageMenu() {
  final dismiss = _dismissActiveMessageMenu;
  if (dismiss == null) return;
  _dismissActiveMessageMenu = null;
  dismiss();
}

/// Shows the menu beside [anchor] and returns what the user picked, or null.
///
/// [anchor] is the bubble in global coordinates. Any press outside the menu
/// dismisses it, matching Nagram/Telegram Desktop; back and Escape also close
/// it. At most one menu is open; [dismissActiveMessageMenu] closes it from the
/// caller's side.
Future<MessageMenuResult?> showMessageMenu(
  BuildContext context, {
  required MessageActions actions,
  required Rect anchor,
  List<String> quickReactions = kQuickReactions,
  bool preferSide = true,
  Offset? pointer,
  bool edited = false,
}) {
  // One menu at a time. Dismiss the previous overlay before measuring a new
  // anchor, so its barrier cannot survive and swallow the next tap.
  dismissActiveMessageMenu();

  final route = ModalRoute.of(context);
  final overlay = Overlay.of(context);
  final overlayBox = overlay.context.findRenderObject() as RenderBox?;
  final menuAnchor = pointer == null
      ? anchor
      : Rect.fromPoints(pointer, pointer);
  final localAnchor = overlayBox == null
      ? menuAnchor
      : Rect.fromPoints(
          overlayBox.globalToLocal(menuAnchor.topLeft),
          overlayBox.globalToLocal(menuAnchor.bottomRight),
        );
  final completer = Completer<MessageMenuResult?>();
  final menuKey = GlobalKey<_AnchoredMessageMenuState>();
  late final OverlayEntry entry;
  late final LocalHistoryEntry history;
  late final VoidCallback dismissThis;
  void finish(MessageMenuResult? result) {
    if (completer.isCompleted) return;
    if (identical(_dismissActiveMessageMenu, dismissThis)) {
      _dismissActiveMessageMenu = null;
    }
    completer.complete(result);
    if (route?.isActive == true) history.remove();
    entry.remove();
    entry.dispose();
  }

  dismissThis = () {
    final state = menuKey.currentState;
    if (state != null && state.mounted) {
      state._pick(null);
    } else {
      finish(null);
    }
  };
  _dismissActiveMessageMenu = dismissThis;

  entry = OverlayEntry(
    builder: (context) => _AnchoredMessageMenu(
      key: menuKey,
      anchor: localAnchor,
      actions: actions,
      quickReactions: quickReactions,
      preferSide: pointer == null && preferSide,
      pointerPreferAbove: pointer != null && pointer.dy >= anchor.center.dy,
      edited: edited,
      onPick: finish,
    ),
  );
  history = LocalHistoryEntry(
    onRemove: dismissThis,
    impliesAppBarDismissal: false,
  );
  route?.addLocalHistoryEntry(history);
  // A replaced route or a removed navigator can unmount the overlay without
  // a back gesture. Release the pending result and the global callback too.
  entry.addListener(() {
    if (!entry.mounted && !completer.isCompleted) {
      scheduleMicrotask(dismissThis);
    }
  });
  overlay.insert(entry);
  return completer.future;
}

/// A vertical action list with the reaction row on top.
///
/// The grid was compact but its two-line cells made the labels hard to scan.
/// A list keeps the icon beside the verb, so the destructive row can sit last
/// and the reaction row can be reached without closing the menu. The trailing
/// arrow opens a fuller palette in place of the action list: a reaction should
/// not force the reader to choose between emoji and commands.
class _AnchoredMessageMenu extends StatefulWidget {
  const _AnchoredMessageMenu({
    super.key,
    required this.anchor,
    required this.actions,
    required this.quickReactions,
    required this.preferSide,
    required this.pointerPreferAbove,
    required this.edited,
    required this.onPick,
  });

  final Rect anchor;
  final MessageActions actions;
  final List<String> quickReactions;
  final bool preferSide;
  final bool pointerPreferAbove;
  final bool edited;
  final void Function(MessageMenuResult? result) onPick;

  @override
  State<_AnchoredMessageMenu> createState() => _AnchoredMessageMenuState();
}

class _AnchoredMessageMenuState extends State<_AnchoredMessageMenu>
    with TickerProviderStateMixin {
  static const _pickerWidth = 360.0;
  static const _desktopQuickLimit = 6;
  // Space for both circles and the rounded end of the reaction pill.
  static const _mobileTailGutter = 44.0;

  static double _actionTop(AppMenuMetrics metrics) =>
      metrics.reactionHeight + (metrics.desktop ? 12 : 10);

  bool get _anchorCardTop =>
      widget.actions.canReact && !widget.pointerPreferAbove;

  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: menuRevealDuration,
  );
  late final AnimationController _scrim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    reverseDuration: mobileMenuDismissDuration,
  );
  late final AnimationController _paletteOpacity = AnimationController(
    vsync: this,
    value: 1,
  );
  final _focusNode = FocusNode(debugLabel: 'message-menu');
  final _menuSizeKey = GlobalKey();
  final _pickerSurfaceKey = GlobalKey();
  double? _pointerPlacementHeight;
  Size? _collapsingPaletteSize;
  bool _moreReactions = false;
  bool _closing = false;
  int _selected = -1;

  bool _entranceStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entranceStarted) return;
    _entranceStarted = true;
    final desktop = AppLayout.of(context) == AppLayout.desktop;
    final enter = desktop
        ? desktopMenuShowDuration
        : widget.actions.canReact
        ? kMotionBase
        : mobileMenuShowDuration;
    final exit = desktop ? desktopMenuHideDuration : mobileMenuDismissDuration;
    _entrance.duration = motionDuration(context, enter);
    _entrance.reverseDuration = motionDuration(context, exit);
    if (desktop || (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _scrim.value = 1;
    } else {
      _scrim.forward();
    }
    if (_entrance.duration == Duration.zero) {
      _entrance.value = 1;
    } else {
      _entrance.forward();
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _entrance.dispose();
    _scrim.dispose();
    _paletteOpacity.dispose();
    super.dispose();
  }

  /// Runs the exit animation before handing the result back, so the overlay
  /// does not disappear in one frame after the user taps an item.
  void _pick(MessageMenuResult? result) {
    if (_closing) return;
    _closing = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _scrim.value = 0;
      widget.onPick(result);
      return;
    }
    final scrimReverse = _scrim.reverse();
    _entrance.reverse().whenComplete(() {
      if (_scrim.isAnimating) {
        scrimReverse.whenComplete(() => widget.onPick(result));
      } else {
        widget.onPick(result);
      }
    });
  }

  void _closePalette() {
    if (_closing || !_moreReactions) return;
    final duration = motionDuration(context, kMotionBase);
    _focusNode.requestFocus();
    setState(() {
      _collapsingPaletteSize = duration == Duration.zero
          ? null
          : _pickerSurfaceKey.currentContext?.size;
      _moreReactions = false;
    });
    if (duration == Duration.zero) {
      return;
    }
    _paletteOpacity
        .animateTo(0, duration: duration, curve: kMotionBaseCurve)
        .whenComplete(() {
          if (mounted && !_moreReactions) {
            setState(() => _collapsingPaletteSize = null);
          }
        });
  }

  void _openPalette() {
    if (_closing) return;
    _paletteOpacity.value = 1;
    final desktopPointer =
        !widget.preferSide && AppLayout.of(context) == AppLayout.desktop;
    setState(() {
      _collapsingPaletteSize = null;
      if (desktopPointer) {
        _pointerPlacementHeight ??= _menuSizeKey.currentContext?.size?.height;
      }
      _moreReactions = true;
      _selected = -1;
    });
  }

  List<List<_MenuItem>> _itemGroups(AppLocalizations l10n) {
    final actions = widget.actions;
    final groups = <List<_MenuItem>>[];
    var current = <_MenuItem>[];
    void add(_MenuItem item) => current.add(item);
    void flush() {
      if (current.isEmpty) return;
      groups.add(current);
      current = <_MenuItem>[];
    }

    if (actions.canReply) {
      add(
        _MenuItem(
          icon: Icons.reply,
          label: l10n.reply,
          action: MessageAction.reply,
        ),
      );
    }
    if (actions.canOnlyThisThread) {
      add(
        _MenuItem(
          icon: Icons.filter_list,
          label: actions.startsThread ? l10n.startThread : l10n.onlyThisThread,
          action: MessageAction.onlyThisThread,
        ),
      );
    }
    flush();

    if (actions.canCopy) {
      add(
        _MenuItem(
          icon: Icons.copy,
          label: l10n.copyText,
          action: MessageAction.copy,
        ),
      );
    }
    if (actions.canTranslate) {
      add(
        _MenuItem(
          icon: Icons.translate,
          label: l10n.translate,
          action: MessageAction.translate,
        ),
      );
    }
    if (actions.canForward) {
      add(
        _MenuItem(
          icon: Icons.forward,
          label: l10n.forward,
          action: MessageAction.forward,
        ),
      );
    }
    flush();

    if (actions.canSaveFile) {
      add(
        _MenuItem(
          icon: Icons.save_alt,
          label: l10n.saveFile,
          action: MessageAction.saveFile,
        ),
      );
    }
    if (actions.canSaveSticker) {
      add(
        _MenuItem(
          icon: Icons.emoji_emotions_outlined,
          label: l10n.saveSticker,
          action: MessageAction.saveSticker,
        ),
      );
    }
    if (actions.canAddStickerPack) {
      add(
        _MenuItem(
          icon: Icons.add_reaction_outlined,
          label: l10n.stickerAddPack,
          action: MessageAction.addStickerPack,
        ),
      );
    }
    if (actions.canEdit) {
      add(
        _MenuItem(
          icon: Icons.push_pin_outlined,
          label: actions.isPinned ? l10n.unpin : l10n.pin,
          action: MessageAction.pin,
        ),
      );
      add(
        _MenuItem(
          icon: Icons.edit_outlined,
          label: l10n.edit,
          action: MessageAction.edit,
        ),
      );
    }
    if (actions.canSelect) {
      add(
        _MenuItem(
          icon: Icons.checklist,
          label: l10n.select,
          action: MessageAction.select,
        ),
      );
    }
    if (actions.canSelectUpTo) {
      add(
        _MenuItem(
          icon: Icons.playlist_add_check,
          label: l10n.selectUpToMessage,
          action: MessageAction.selectUpTo,
        ),
      );
    }
    flush();

    if (actions.canCopySelected) {
      add(
        _MenuItem(
          icon: Icons.copy,
          label: l10n.copySelectedMessages,
          action: MessageAction.copySelected,
        ),
      );
    }
    if (actions.canForwardSelected) {
      add(
        _MenuItem(
          icon: Icons.forward,
          label: l10n.forwardSelectedMessages,
          action: MessageAction.forwardSelected,
        ),
      );
    }
    if (actions.canPinSelected) {
      add(
        _MenuItem(
          icon: Icons.push_pin_outlined,
          label: l10n.pinSelectedMessages,
          action: MessageAction.pinSelected,
        ),
      );
    }
    if (actions.canUnpinSelected) {
      add(
        _MenuItem(
          icon: Icons.push_pin,
          label: l10n.unpinSelectedMessages,
          action: MessageAction.unpinSelected,
        ),
      );
    }
    flush();

    if (actions.canClearSelection) {
      add(
        _MenuItem(
          icon: Icons.deselect,
          label: l10n.clearSelection,
          action: MessageAction.clearSelection,
        ),
      );
    }
    flush();

    if (actions.canCopyLink) {
      add(
        _MenuItem(
          icon: Icons.link,
          label: l10n.copyEventLink,
          action: MessageAction.copyLink,
        ),
      );
    }
    if (actions.canReport) {
      add(
        _MenuItem(
          icon: Icons.flag_outlined,
          label: l10n.reportMessage,
          action: MessageAction.report,
        ),
      );
    }
    add(
      _MenuItem(
        icon: Icons.info_outline,
        label: l10n.details,
        action: MessageAction.details,
      ),
    );
    flush();

    if (actions.canRetract) {
      add(
        _MenuItem(
          icon: Icons.undo,
          label: l10n.retractMessage,
          action: MessageAction.retract,
          danger: true,
        ),
      );
    }
    if (actions.canRetractSelected) {
      add(
        _MenuItem(
          icon: Icons.undo,
          label: l10n.retractSelectedMessages,
          action: MessageAction.retractSelected,
          danger: true,
        ),
      );
    }
    flush();
    return groups;
  }

  /// One tap target for an emoji. [fromMore] tells the caller to promote it
  /// into the front row, so the next menu shows it without reopening the
  /// palette.
  Widget _emojiTap(String emoji, {required bool fromMore}) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: const CircleBorder(),
        hoverColor: scheme.onSurface.withValues(alpha: 0.06),
        splashColor: scheme.primary.withValues(alpha: 0.10),
        onTap: () => _pick(MessageMenuReaction(emoji, fromMore: fromMore)),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              emoji,
              style: emojiTextStyle(
                fontSize: AppMenuMetrics.of(context).reactionEmoji,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _revealedReactions(
    BuildContext context,
    double width,
    double endInset,
  ) {
    final metrics = AppMenuMetrics.of(context);
    final l = context.l10n;
    if (metrics.desktop) {
      return _reactionBar(
        context,
        l,
        quickLimit: _desktopQuickLimit,
        tailInset: 0,
      );
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final slots = (width - 2 * metrics.reactionPadding) ~/ metrics.reactionSlot;
    final quickLimit = (slots - 1).clamp(1, kQuickReactionSlots);
    // The large circle sits just past the card's trailing corner. Sliding the
    // menu at a screen edge must move the pill, both circles and card together.
    Widget bar(double progress) => _reactionBar(
      context,
      l,
      quickLimit: quickLimit,
      tailInset: endInset - 12,
      bubbleProgress: progress,
    );
    if (MediaQuery.disableAnimationsOf(context)) return bar(1);
    return AnimatedBuilder(
      animation: _entrance,
      builder: (context, _) {
        if (_entrance.status == AnimationStatus.reverse) return bar(1);
        final progress = androidOvershoot(_entrance.value, 0.5);
        final visible = progress.clamp(0.25, 1.0);
        return Transform.scale(
          scale: progress,
          alignment: Alignment(rtl ? -0.75 : 0.75, 0),
          child: ClipRect(
            clipper: _ReactionRevealClipper(visible, rtl),
            child: bar((visible - 0.25) / 0.75),
          ),
        );
      },
    );
  }

  Widget _reactionBar(
    BuildContext context,
    AppLocalizations l10n, {
    double bubbleProgress = 1,
    required int quickLimit,
    required double tailInset,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final metrics = AppMenuMetrics.of(context);
    final slot = metrics.reactionSlot;
    final circle = slot - 2;
    final pillHeight = metrics.reactionHeight;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final totalHeight =
        pillHeight + (metrics.desktop ? 12 : reactionTailHeight);
    final quick = widget.quickReactions.take(quickLimit);
    final fill = metrics.desktop
        ? glassFillColor(scheme, alpha: dark ? 0.82 : 0.78)
        : glassMenuFillColor(scheme);
    final direction = Directionality.of(context);
    Path shape(Size size) => metrics.desktop
        ? _desktopReactionShape(size, pillHeight, bubbleProgress)
        : reactionGlassPath(
            size,
            pillHeight,
            bubbleProgress: bubbleProgress,
            tailInset: tailInset,
            direction: direction,
          );
    return CustomPaint(
      painter: dark
          ? null
          : GlassShapeShadowPainter(
              pathBuilder: shape,
              shadow: metrics.cardShadow,
            ),
      child: ClipPath(
        clipper: GlassPathClipper(shape),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: kGlassBlurSigma,
            sigmaY: kGlassBlurSigma,
          ),
          child: CustomPaint(
            foregroundPainter: metrics.desktop
                ? null
                : nagramMenuRim(pillHeight / 2, pathBuilder: shape),
            child: ColoredBox(
              color: fill,
              child: SizedBox(
                height: totalHeight,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    height: pillHeight,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: metrics.reactionPadding,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.center,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final emoji in quick)
                              SizedBox(
                                width: slot,
                                height: pillHeight,
                                child: Center(
                                  child: SizedBox.square(
                                    dimension: circle,
                                    child: _emojiTap(emoji, fromMore: false),
                                  ),
                                ),
                              ),
                            SizedBox(
                              width: slot,
                              height: pillHeight,
                              child: Center(
                                child: SizedBox.square(
                                  dimension: metrics.desktop ? 22 : 30,
                                  child: Tooltip(
                                    message: l10n.react,
                                    child: Material(
                                      color: metrics.desktop
                                          ? Color.lerp(
                                              scheme.onSurfaceVariant,
                                              scheme.surface,
                                              0.72,
                                            )
                                          : Color.lerp(
                                              scheme.onSurfaceVariant,
                                              scheme.surface,
                                              0.7,
                                            ),
                                      shape: const CircleBorder(),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        customBorder: const CircleBorder(),
                                        hoverColor: scheme.onSurface.withValues(
                                          alpha: 0.10,
                                        ),
                                        splashColor: scheme.onSurface
                                            .withValues(alpha: 0.12),
                                        onTap: _openPalette,
                                        child: Icon(
                                          Icons.keyboard_arrow_down,
                                          size: metrics.desktop ? 20 : 18,
                                          color: metrics.desktop
                                              ? scheme.onSurfaceVariant
                                              : scheme.surface,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pickerCard(BuildContext context) {
    return SizedBox(
      key: const ValueKey('emoji-picker'),
      width: _pickerWidth,
      height: 440,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          primary: false,
          child: SizedBox(
            height: math.max(160, constraints.maxHeight),
            child: EmojiPickerPanel(
              onPick: (emoji) =>
                  _pick(MessageMenuReaction(emoji, fromMore: true)),
              leading: IconButton(
                onPressed: _closePalette,
                iconSize: 20,
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<AppMenuEntry<MessageMenuResult>> _actionEntries(AppLocalizations l10n) {
    final entries = <AppMenuEntry<MessageMenuResult>>[];
    final groups = _itemGroups(l10n);
    for (final group in groups) {
      for (final item in group) {
        entries.add(
          AppMenuEntry<MessageMenuResult>(
            value: MessageMenuAction(item.action),
            label: item.label,
            icon: item.icon,
            danger: item.danger,
            dividerBefore: entries.isNotEmpty && item == group.first,
          ),
        );
      }
    }
    return entries;
  }

  Widget _actionCard(
    BuildContext context,
    List<AppMenuEntry<MessageMenuResult>> entries,
  ) {
    final list = AppMenuList<MessageMenuResult>(
      entries: entries,
      selectedIndex: _selected >= 0 && _selected < entries.length
          ? _selected
          : null,
      onSelected: _pick,
    );
    return SingleChildScrollView(
      primary: false,
      child: widget.edited && !AppMenuMetrics.of(context).desktop
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _editedMessageLabel(context),
                const AppMenuDivider(),
                list,
              ],
            )
          : list,
    );
  }

  void _moveSelection(int delta, int count) {
    if (count <= 0) return;
    setState(() {
      if (_selected < 0 || _selected >= count) {
        _selected = delta > 0 ? 0 : count - 1;
      } else {
        _selected = (_selected + delta) % count;
        if (_selected < 0) _selected += count;
      }
    });
  }

  Widget _menuSurface(
    BuildContext context,
    double actionWidth,
    double panelWidth,
    List<AppMenuEntry<MessageMenuResult>> entries,
  ) {
    final metrics = AppMenuMetrics.of(context);
    final duration = motionDuration(context, kMotionBase);
    final theme = Theme.of(context);
    final menuFill = metrics.desktop
        ? theme.colorScheme.surfaceContainerHigh.withValues(
            alpha: theme.brightness == Brightness.dark ? 0.89 : 0.86,
          )
        : glassMenuFillColor(theme.colorScheme);
    final showReactions = widget.actions.canReact && !_moreReactions;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final topEnd = rtl ? Alignment.topLeft : Alignment.topRight;
    final cardInsets = showReactions && !metrics.desktop
        ? _mobileCardInsets(panelWidth, actionWidth)
        : EdgeInsetsDirectional.zero;
    Widget actionCard = AppMenuCard(
      key: const ValueKey('message-actions'),
      width: actionWidth,
      shadow: true,
      surfaceColor: menuFill,
      cornerRadius: AppDimens.menuRadius,
      padding: metrics.desktop
          ? const EdgeInsets.symmetric(vertical: 4)
          : EdgeInsets.zero,
      child: _actionCard(context, entries),
    );
    if (!metrics.desktop) {
      if (_anchorCardTop) {
        // Keep the tail on the tapped row even for long menus. Only the
        // actions scroll; the full picker can still expand into the space above.
        actionCard = ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.max(
              metrics.rowMinHeight * 2,
              AnchoredPanel.spaceBelowPointer(context),
            ),
          ),
          child: actionCard,
        );
      }
      final card = actionCard;
      actionCard = AnimatedBuilder(
        animation: _entrance,
        child: card,
        builder: (context, child) {
          if (_entrance.status == AnimationStatus.reverse ||
              (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
            return child!;
          }
          final t = _entrance.value.clamp(0.0, 1.0);
          if (widget.actions.canReact) {
            final progress = androidOvershoot(t, 0.5);
            return Opacity(
              opacity: progress.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 0.5 + 0.5 * progress,
                alignment: topEnd,
                child: child,
              ),
            );
          }
          final alphaT = (t * 200 / 150).clamp(0.0, 1.0);
          final alpha = androidAccelerateDecelerate(alphaT);
          final scale = 0.95 + 0.05 * androidOvershoot(t, 2.0);
          return Opacity(
            opacity: alpha,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.bottomRight,
              child: child,
            ),
          );
        },
      );
    }
    final attachAbove =
        metrics.desktop && AnchoredPanel.pointerAttachedAbove(context);
    final paletteSize = duration == Duration.zero
        ? null
        : _collapsingPaletteSize;
    final palette = _moreReactions || paletteSize != null
        ? FadeTransition(
            opacity: _paletteOpacity,
            child: AppMenuCard(
              key: _pickerSurfaceKey,
              surfaceColor: menuFill,
              cornerRadius: AppDimens.menuRadius,
              padding: EdgeInsets.zero,
              shadow: true,
              child: _pickerCard(context),
            ),
          )
        : null;
    final content = _moreReactions
        ? palette!
        : Stack(
            key: const ValueKey('actions-mode'),
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            children: [
              if (showReactions)
                _revealedReactions(context, panelWidth, cardInsets.end),
              Padding(
                padding: cardInsets.copyWith(
                  top: showReactions ? _actionTop(metrics) : 0,
                ),
                child: actionCard,
              ),
            ],
          );
    // Size the child inside AnimatedSize: a tight width from AnchoredPanel
    // would otherwise jump to the picker width before the first frame.
    final alignment = !metrics.desktop
        ? topEnd
        : attachAbove
        ? Alignment.bottomCenter
        : Alignment.topCenter;
    final sized = SizedBox(
      width: panelWidth,
      child: Stack(
        alignment: alignment,
        clipBehavior: Clip.none,
        children: [
          content,
          if (paletteSize != null)
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: ExcludeFocus(
                    child: OverflowBox(
                      alignment: alignment,
                      minWidth: paletteSize.width,
                      maxWidth: paletteSize.width,
                      minHeight: paletteSize.height,
                      maxHeight: paletteSize.height,
                      child: palette,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final animated = SizedBox(
      key: _menuSizeKey,
      child: duration == Duration.zero
          ? sized
          : ClipRect(
              clipBehavior: paletteSize == null ? Clip.none : Clip.hardEdge,
              child: AnimatedSize(
                duration: duration,
                curve: kMotionBaseCurve,
                alignment: alignment,
                clipBehavior: Clip.hardEdge,
                onEnd: () {
                  if (!_moreReactions && _pointerPlacementHeight != null) {
                    setState(() => _pointerPlacementHeight = null);
                  }
                },
                child: sized,
              ),
            ),
    );
    if (metrics.desktop || duration == Duration.zero) return animated;
    return AnimatedBuilder(
      animation: _entrance,
      child: animated,
      builder: (context, child) {
        if (_entrance.status != AnimationStatus.reverse) {
          return child!;
        }
        final t = _entrance.value.clamp(0.0, 1.0);
        final curved = androidAccelerateDecelerate(1 - t);
        return Opacity(
          opacity: 1 - curved,
          child: Transform.translate(
            offset: Offset(0, -5 * curved),
            child: child,
          ),
        );
      },
    );
  }

  Widget _editedMessageLabel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelLarge
        ?.copyWith(color: scheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(context.l10n.edited, style: style),
      ),
    );
  }

  // As in Nagram's ChatScrimPopupContainerLayout, the card shifts part of
  // the way into the extra width of the pill. The tail has its own gutter.
  EdgeInsetsDirectional _mobileCardInsets(double width, double actionWidth) {
    final spare = math.max(width - actionWidth, _mobileTailGutter);
    final start = math.min(16 + spare / 4, spare - _mobileTailGutter);
    return EdgeInsetsDirectional.only(start: start, end: spare - start);
  }

  Offset _mobilePosition(Rect target, Size bounds, Size panel, bool rtl) {
    final tap = target.center;
    const pointerGap = 20.0;
    final x = rtl
        ? math.min(bounds.width - panel.width - 8, tap.dx + pointerGap)
        : math.max(8.0, tap.dx - panel.width - pointerGap);
    if (_anchorCardTop) {
      return Offset(x, tap.dy - _actionTop(AppMenuMetrics.mobileMetrics));
    }
    // Lower taps retain Nagram's placement: keep up to 240 dp of the
    // transparent popup below the tap, then slide the entire group up.
    final top = widget.actions.canReact ? 50.0 + 4 : 8.0;
    const bottom = 48.0 + 8;
    final y = tap.dy + math.min(top, 240 - panel.height - bottom);
    final room = bounds.height - panel.height;
    // AnchoredPanel already reserves 8 dp at each safe edge. Give up extra
    // space first when the keyboard or a small window constrains the menu.
    final minY = math.min(top + 16, room / 2);
    final maxY = math.max(minY, room - bottom);
    return Offset(x, y.clamp(minY, maxY));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics = AppMenuMetrics.of(context);
    final desktop = metrics.desktop;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final entries = _actionEntries(context.l10n);
    final actionWidth = metrics.widthFor(
      context,
      entries.map((entry) => entry.label),
    );
    final quickCount = math.min(
      desktop ? _desktopQuickLimit : kQuickReactionSlots,
      widget.quickReactions.length,
    );
    final reactionWidth =
        metrics.reactionSlot * (quickCount + 1) + metrics.reactionPadding * 2;
    final panelWidth = _moreReactions
        ? _pickerWidth
        : widget.actions.canReact
        ? math.max(
            actionWidth + (desktop ? 0 : _mobileTailGutter),
            reactionWidth,
          )
        : actionWidth;
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (_moreReactions) {
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            _closePalette();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.escape) {
          _pick(null);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowDown) {
          _moveSelection(1, entries.length);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          _moveSelection(-1, entries.length);
          return KeyEventResult.handled;
        }
        if ((key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.numpadEnter) &&
            _selected >= 0 &&
            _selected < entries.length) {
          _pick(entries[_selected].value);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!desktop)
            Positioned.fill(
              child: IgnorePointer(
                child: FadeTransition(
                  opacity: _scrim,
                  child: ColoredBox(color: scheme.scrim.withValues(alpha: 0.2)),
                ),
              ),
            ),
          _MenuBarrier(onDismiss: () => _pick(null)),
          AnchoredPanel(
            anchor: widget.anchor,
            animation: kAlwaysCompleteAnimation,
            showTip: false,
            card: false,
            preferSide: desktop && widget.preferSide,
            preferBelow: desktop && !widget.preferSide,
            pointerPosition: desktop
                ? null
                : (target, bounds, panel) =>
                      _mobilePosition(target, bounds, panel, rtl),
            pointerPreferAbove: desktop && widget.pointerPreferAbove,
            width: panelWidth,
            sizeToChild: true,
            pointerPlacementHeight:
                motionDuration(context, kMotionBase) == Duration.zero
                ? null
                : _pointerPlacementHeight,
            alignSideStart: desktop && widget.preferSide,
            gap: desktop ? 5 : 8,
            sideGap: 13,
            revealBuilder: desktop
                ? (context, placement, child) => PanelMenuReveal(
                    animation: _entrance,
                    desktop: true,
                    alignment: placement,
                    shadow: false,
                    child: child,
                  )
                : null,
            child: LayoutBuilder(
              builder: (context, constraints) => _menuSurface(
                context,
                actionWidth,
                constraints.constrainWidth(panelWidth),
                entries,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReactionRevealClipper extends CustomClipper<Rect> {
  const _ReactionRevealClipper(this.fraction, this.rtl);

  final double fraction;
  final bool rtl;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
    rtl ? 0 : size.width * (1 - fraction),
    0,
    size.width * fraction,
    size.height,
  );

  @override
  bool shouldReclip(_ReactionRevealClipper oldClipper) =>
      oldClipper.fraction != fraction || oldClipper.rtl != rtl;
}

Path _desktopReactionShape(
  Size size,
  double pillHeight,
  double bubbleProgress,
) {
  final width = size.width;
  const cornerRadius = 20.0;
  final tailProgress = bubbleProgress.clamp(0.0, 1.0);
  final body = Path()
    ..addRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, width, pillHeight),
        const Radius.circular(cornerRadius),
      ),
    );
  final tailCenter = Offset(width - 25, pillHeight - 3);
  final tail = Path();
  if (tailProgress > 0) {
    tail.addOval(Rect.fromCircle(center: tailCenter, radius: 8 * tailProgress));
    tail.addOval(
      Rect.fromCircle(
        center: tailCenter.translate(3 * tailProgress, 11 * tailProgress),
        radius: 3.5 * tailProgress,
      ),
    );
  }
  return Path.combine(PathOperation.union, body, tail);
}

/// Full-screen dismiss target behind the menu: any press outside closes it.
class _MenuBarrier extends LeafRenderObjectWidget {
  const _MenuBarrier({required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _MenuBarrierBox(onDismiss: onDismiss);
  }

  @override
  void updateRenderObject(BuildContext context, _MenuBarrierBox renderObject) {
    renderObject.onDismiss = onDismiss;
  }
}

class _MenuBarrierBox extends RenderBox {
  _MenuBarrierBox({required this._onDismiss});

  VoidCallback _onDismiss;

  set onDismiss(VoidCallback value) => _onDismiss = value;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    result.add(BoxHitTestEntry(this, position));
    return true;
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) _onDismiss();
  }
}

/// The action bar shown while messages are selected.
///
/// Replaces the input bar rather than sitting above it, for the same reason the
/// edit composer does: two things that both accept input in one chat is
/// ambiguous about where a keystroke goes.
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.count,
    required this.onForward,
    required this.onDelete,
    required this.onCancel,
  });

  final int count;
  final VoidCallback onForward;
  final VoidCallback onDelete;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(
            children: [
              IconButton(
                onPressed: onCancel,
                icon: const Icon(Icons.close),
                tooltip: l10n.cancel,
              ),
              Expanded(
                child: Text(
                  count == 0 ? l10n.selectMessages : l10n.selectedCount(count),
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
              IconButton(
                onPressed: count == 0 ? null : onForward,
                icon: const Icon(Icons.forward),
                tooltip: l10n.forward,
              ),
              IconButton(
                // Retract only our own messages, and only where it can
                // actually work: XEP-0424 is per message, so a mixed selection
                // retracts the subset we sent and says so.
                onPressed: count == 0 ? null : onDelete,
                icon: const Icon(Icons.undo),
                tooltip: l10n.retractMine,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The strip above the input bar while a reply is being written.
///
/// Above the input rather than in it: the text being typed is the reply, and
/// mixing a quote into the same field means the user edits their own reply by
/// accident.
class ReplyPreview extends StatelessWidget {
  const ReplyPreview({
    super.key,
    required this.author,
    required this.body,
    required this.onCancel,
    this.onTap,
  });

  final String author;
  final String body;
  final VoidCallback onCancel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppDimens.inputRadius),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(width: 12),
              Icon(Icons.reply, size: 20, color: theme.colorScheme.primary),
              Expanded(
                child: InkWell(
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(13, 7, 15, 7),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (author.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.primary,
                                  ),
                            ),
                          ),
                        if (body.isNotEmpty)
                          Text(
                            body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.3,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                onPressed: onCancel,
                icon: const Icon(Icons.cancel_outlined, size: 22),
                tooltip: l10n.cancelReply,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown instead of the message while it is being corrected.
class EditComposer extends ConsumerStatefulWidget {
  const EditComposer({
    super.key,
    required this.initialText,
    required this.onSubmit,
    required this.onCancel,
    this.desktop = false,
  });

  final String initialText;
  final Future<void> Function(String body) onSubmit;
  final VoidCallback onCancel;

  /// Desktop keeps the same send-key preference and Escape-to-cancel as the
  /// compose field.
  final bool desktop;

  @override
  ConsumerState<EditComposer> createState() => _EditComposerState();
}

class _EditComposerState extends ConsumerState<EditComposer> {
  late final _controller = TextEditingController(text: widget.initialText);
  final _focus = FocusNode();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Select-all, so the common case — fixing a typo — is a straight
    // overwrite rather than a dance with the cursor.
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initialText.length,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.onSubmit(text);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final desktopShortcuts = widget.desktop && isDesktopSendShortcutHost;
    final sendWithEnter = desktopShortcuts && ref.watch(sendWithEnterProvider);
    void submit() => unawaited(_submit());
    void cancel() {
      if (!_busy) widget.onCancel();
    }

    final field = TextField(
      controller: _controller,
      focusNode: _focus,
      minLines: 1,
      maxLines: 6,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      decoration: InputDecoration(
        isDense: true,
        hintText: l10n.editMessageHint,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      ),
      onSubmitted: (_) => submit(),
    );
    final shortcutField = desktopShortcuts
        ? CallbackShortcuts(
            bindings: {
              if (sendWithEnter)
                const SingleActivator(LogicalKeyboardKey.enter): submit,
              const SingleActivator(LogicalKeyboardKey.enter, control: true):
                  submit,
              const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                  submit,
              const SingleActivator(LogicalKeyboardKey.escape): cancel,
            },
            child: field,
          )
        : field;
    return Material(
      color: scheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Material(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppDimens.cardRadius),
            clipBehavior: Clip.antiAlias,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: shortcutField),
                IconButton(
                  onPressed: _busy ? null : widget.onCancel,
                  icon: const Icon(Icons.close),
                  tooltip: l10n.cancel,
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3, right: 4),
                  child: IconButton.filled(
                    onPressed: _busy ? null : submit,
                    icon: const Icon(Icons.check),
                    tooltip: l10n.save,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The plain-text notice shown above an unencrypted conversation.
///
/// Persistent rather than a one-time banner, because the condition does not
/// change while the user reads it: a message sent now is readable by whoever
/// stores it, and no later event makes that untrue.
class PlaintextNotice extends StatelessWidget {
  const PlaintextNotice({super.key, required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Icon(
              Icons.lock_open,
              size: 14,
              color: theme.colorScheme.onErrorContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                context.l10n.messagesNotEncrypted,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
