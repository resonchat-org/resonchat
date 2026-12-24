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

import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/anchored_panel.dart';
import 'package:resonchat/ui_core/windows/context_menu.dart';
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
    required this.canCopySelection,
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

  /// Copy only the range the user has selected in a text message.
  ///
  /// Separate from [canCopy], which copies the whole body. Images and other
  /// files do not offer it.
  final bool canCopySelection;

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
    canCopySelection: false,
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
    canCopySelection: false,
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
    bool canCopySelection = false,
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
      canCopySelection: decrypted && !retracted && canCopySelection,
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
      !canCopySelection &&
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
  copySelection,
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
/// [anchor] is the bubble in global coordinates. Taps outside the bubble and
/// the menu dismiss it; taps on the bubble pass through so a text selection
/// can be adjusted. At most one menu is open; [dismissActiveMessageMenu]
/// closes it from the caller's side.
Future<MessageMenuResult?> showMessageMenu(
  BuildContext context, {
  required MessageActions actions,
  required Rect anchor,
  List<String> quickReactions = kQuickReactions,
}) {
  // One menu at a time. Dismiss the previous overlay before measuring a new
  // anchor, so its barrier cannot survive and swallow the next tap.
  dismissActiveMessageMenu();

  final route = ModalRoute.of(context);
  final overlay = Overlay.of(context);
  final overlayBox = overlay.context.findRenderObject() as RenderBox?;
  final localAnchor = overlayBox == null
      ? anchor
      : Rect.fromPoints(
          overlayBox.globalToLocal(anchor.topLeft),
          overlayBox.globalToLocal(anchor.bottomRight),
        );
  final completer = Completer<MessageMenuResult?>();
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

  dismissThis = () => finish(null);
  _dismissActiveMessageMenu = dismissThis;

  entry = OverlayEntry(
    builder: (context) => _AnchoredMessageMenu(
      anchor: localAnchor,
      actions: actions,
      quickReactions: quickReactions,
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
    required this.anchor,
    required this.actions,
    required this.quickReactions,
    required this.onPick,
  });

  final Rect anchor;
  final MessageActions actions;
  final List<String> quickReactions;
  final void Function(MessageMenuResult? result) onPick;

  @override
  State<_AnchoredMessageMenu> createState() => _AnchoredMessageMenuState();
}

class _AnchoredMessageMenuState extends State<_AnchoredMessageMenu>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: menuRevealDuration,
  );
  bool _moreReactions = false;
  bool _closing = false;

  List<String> get _quick =>
      widget.quickReactions.take(kQuickReactionSlots).toList(growable: false);

  bool _entranceStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entranceStarted) return;
    _entranceStarted = true;
    final duration = motionDuration(context, menuRevealDuration);
    _entrance.duration = duration;
    if (duration == Duration.zero) {
      _entrance.value = 1;
    } else {
      _entrance.forward();
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  /// Runs the exit animation before handing the result back, so the overlay
  /// does not disappear in one frame after the user taps an item.
  void _pick(MessageMenuResult? result) {
    if (_closing) return;
    _closing = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      widget.onPick(result);
      return;
    }
    _entrance.reverse().whenComplete(() => widget.onPick(result));
  }

  void _closePalette() {
    setState(() => _moreReactions = false);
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
    if (actions.canCopySelection) {
      add(
        _MenuItem(
          icon: Icons.highlight_alt,
          label: l10n.copySelection,
          action: MessageAction.copySelection,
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

  Widget _reactionBar(BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final metrics = AppMenuMetrics.of(context);
    final slot = metrics.reactionSlot;
    final circle = slot - 2;
    return Material(
      elevation: 6,
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: StadiumBorder(
        side: metrics.desktop
            ? BorderSide.none
            : BorderSide(
                color: scheme.surfaceBright.withValues(
                  alpha: dark ? 0.16 : 0.42,
                ),
                width: 0.7,
              ),
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: ColoredBox(
          color: scheme.surfaceContainerHigh.withValues(
            alpha: dark ? 0.85 : 0.825,
          ),
          child: SizedBox(
            height: metrics.reactionHeight,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: metrics.reactionPadding,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, emoji) in _quick.indexed) ...[
                    if (index > 0) const SizedBox(width: 2),
                    SizedBox(
                      width: slot,
                      height: metrics.reactionHeight,
                      child: Center(
                        child: SizedBox.square(
                          dimension: circle.toDouble(),
                          child: _emojiTap(emoji, fromMore: false),
                        ),
                      ),
                    ),
                  ],
                  if (_quick.isNotEmpty) const SizedBox(width: 2),
                  SizedBox(
                    width: slot,
                    height: metrics.reactionHeight,
                    child: Center(
                      child: SizedBox.square(
                        dimension: circle.toDouble(),
                        child: Tooltip(
                          message: l10n.react,
                          child: Material(
                            color: Colors.transparent,
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              hoverColor: scheme.onSurface.withValues(
                                alpha: 0.10,
                              ),
                              splashColor: scheme.onSurface.withValues(
                                alpha: 0.12,
                              ),
                              onTap: () =>
                                  setState(() => _moreReactions = true),
                              child: Icon(
                                Icons.keyboard_arrow_down,
                                size: metrics.desktop ? 20 : 24,
                                color: scheme.onSurfaceVariant,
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
    );
  }

  Widget _pickerCard(BuildContext context) {
    return SizedBox(
      key: const ValueKey('emoji-picker'),
      width: 360,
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

  Widget _actionCard(BuildContext context) {
    final l = context.l10n;
    final entries = <AppMenuEntry<MessageMenuResult>>[];
    final groups = _itemGroups(l);
    for (var g = 0; g < groups.length; g++) {
      for (var i = 0; i < groups[g].length; i++) {
        final item = groups[g][i];
        entries.add(
          AppMenuEntry<MessageMenuResult>(
            value: MessageMenuAction(item.action),
            label: item.label,
            icon: item.icon,
            danger: item.danger,
            dividerBefore: false,
          ),
        );
      }
    }
    return SingleChildScrollView(
      primary: false,
      child: AppMenuList<MessageMenuResult>(
        entries: entries,
        onSelected: (result) => _pick(result),
      ),
    );
  }

  Widget _menuSurface(BuildContext context) {
    final l = context.l10n;
    final duration = motionDuration(context, kMotionBase);
    final metrics = AppMenuMetrics.of(context);
    final actionWidth = metrics.widthFor(
      context,
      _itemGroups(l).expand((group) => group).map((item) => item.label),
    );
    final content = _moreReactions
        ? KeyedSubtree(
            key: const ValueKey('picker-mode'),
            child: AppMenuCard(
              padding: EdgeInsets.zero,
              child: _pickerCard(context),
            ),
          )
        : KeyedSubtree(
            key: const ValueKey('actions-mode'),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.actions.canReact)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: _reactionBar(context, l),
                  ),
                Flexible(
                  fit: FlexFit.loose,
                  child: AppMenuCard(
                    key: const ValueKey('message-actions'),
                    width: actionWidth,
                    child: _actionCard(context),
                  ),
                ),
              ],
            ),
          );
    return AnimatedSize(
      duration: duration,
      curve: kMotionBaseCurve,
      alignment: Alignment.topLeft,
      child: PageTransitionSwitcher(
        duration: duration,
        layoutBuilder: pageTransitionLayout(alignment: Alignment.topLeft),
        transitionBuilder: (child, primary, secondary) => FadeThroughTransition(
          animation: primary,
          secondaryAnimation: secondary,
          fillColor: Colors.transparent,
          child: child,
        ),
        child: content,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop = AppLayout.of(context) == AppLayout.desktop;
    final scheme = Theme.of(context).colorScheme;
    final metrics = AppMenuMetrics.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!desktop)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(color: scheme.scrim.withValues(alpha: 0.32)),
            ),
          ),
        _MenuBarrier(
          hole: widget.anchor.inflate(28),
          onDismiss: () => _pick(null),
        ),
        AnchoredPanel(
          anchor: widget.anchor,
          animation: _entrance,
          showTip: false,
          card: false,
          gap: metrics.desktop ? 9 : 8,
          child: _menuSurface(context),
        ),
      ],
    );
  }
}

/// Full-screen tap target with a hole over the bubble.
class _MenuBarrier extends LeafRenderObjectWidget {
  const _MenuBarrier({required this.hole, required this.onDismiss});

  final Rect hole;
  final VoidCallback onDismiss;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _MenuBarrierBox(hole: hole, onDismiss: onDismiss);
  }

  @override
  void updateRenderObject(BuildContext context, _MenuBarrierBox renderObject) {
    renderObject
      ..hole = hole
      ..onDismiss = onDismiss;
  }
}

class _MenuBarrierBox extends RenderBox {
  _MenuBarrierBox({required this._hole, required this._onDismiss});

  Rect _hole;
  VoidCallback _onDismiss;

  set hole(Rect value) {
    if (_hole == value) return;
    _hole = value;
    markNeedsPaint();
  }

  set onDismiss(VoidCallback value) => _onDismiss = value;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_hole.contains(position)) return false;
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
