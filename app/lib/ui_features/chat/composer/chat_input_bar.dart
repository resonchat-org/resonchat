// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Composer bar, translated from Telegram for Android's
// `ChatActivityEnterView` (GPL-2.0-or-later).
//
// The mobile bar uses a floating card with the app’s card radius. It
// sits 7dp in from the screen edges and 9dp above the system inset, filled
// with the message-panel colour over a blur of the transcript behind it. The
// card itself is *not* drawn by `ChatActivityEnterView` (that only fills the
// content rect): it is the wrapper `ChatInputViewsContainer`
// (`INPUT_BUBBLE_RADIUS = 22`, `INPUT_BUBBLE_BOTTOM = 9`, `:27`-`:30`), fed a
// `BlurredBackgroundDrawable` with `setPadding(dp(7))`/`setRadius(dp(22))`
// (`:79`-`:88`) and put on screen with 7dp of side margin
// (`ChatActivity.java:8431`, `:4935`). Inside that card the layout is read off
// the enter view item by item:
//
//   * bar and every icon slot are `DEFAULT_HEIGHT` = 44dp with 1dp of top
//     padding (`ChatActivityEnterView.java:6551`, `:2663`);
//   * left: the smiley (`emojiButton`, 44dp, `dp(7.5)` padding → 29dp glyph,
//     `:2723`, `:2760`) on its own rounded tile — the reference gives it a
//     `key_listSelector` fill 1dp in horizontally and 3dp vertically with a
//     19dp radius, i.e. a 42×38 tile, which is the light square behind the
//     smiley in the current design (`:2760`); it becomes a keyboard glyph
//     while the sticker panel is open (`setEmojiButtonImage`, `:13158`);
//   * middle: the message, 18dp, `dp(9)`/`dp(10)` padding, six lines max,
//     starting 8dp after the smiley slot and ending 6dp before the paperclip
//     slot — `createFrame(MATCH_PARENT, WRAP_CONTENT, BOTTOM, 52, 0, 50, 1.5)`
//     with the paperclip slot ending 44dp short of the bar, `:5901`, `:2707`;
//   * then the paperclip (`attachButton`, 44dp, `:2845`);
//   * far right: the reference keeps its own control in the 44dp column — the
//     mic while the field is empty and the paper plane once it has text, which
//     is a 38dp `chat_messagePanelSend` circle inset 3dp (`:3230`-`:3258`,
//     `:10609`).
//   * the card is rounded and holds no divider line — the separation from the
//     transcript comes from the blur and the card's own shadow
//     (`ChatInputViewsContainer.java:79`-`:88`);
//   * hold-to-talk: press the right slot (hold), slide left to arm cancel,
//     with a blinking 10dp `chat_recordedVoiceDot` dot, a 15dp medium
//     `chat_recordTime` timer and a centred "slide to cancel" hint
//     (`:1074`-`:1107`, `:14304`-`:14313`, `:9940`-`:9961`). For the travel we
//     deliberately deviate: the reference's `distCanMove` is
//     min(35% of the width, 140dp) (`:731`, `:3188`), ~126dp on a phone, which
//     reads sluggish, so [cancelSlide] is a fixed 64dp.
//
// The accent comes from the app theme and the glyphs are Material icons.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/linux_cli_types.dart';
import 'package:resonchat/platform/voice_recorder.dart';
import 'package:resonchat/state/chat_preferences.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/overlays/anchored_panel.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';

/// Metrics read off the reference (`ChatActivityEnterView.java`).
class _EnterView {
  const _EnterView._();

  /// `DEFAULT_HEIGHT` — the bar and every icon slot.
  static const double height = 44;
  static const double desktopToolSize = 36;
  static const double desktopGlyph = 20;

  /// The floating card: 7dp of side margin and 9dp under it
  /// (`ChatInputViewsContainer.java:27`-`:30`, `ChatActivity.java:8431`).
  static const double islandMargin = 7;
  static const double islandBottom = 9;

  /// The shared [GlassPanel] frosted surface handles blur, rim and shadow;
  /// `GlassHost` at the app root captures the transcript behind the island.

  /// `emojiButton` is 44dp with `dp(7.5)` of padding, so its glyph is 29dp.
  static const double emojiGlyph = 29;

  /// `msg_input_attach2` / `input_mic` / `send_plane_24` are 24dp glyphs.
  static const double glyph = 24;

  /// Message text: 18dp, vertically centred inside the 44dp slot.
  static const double fontSize = 18;
  static const int maxLines = 6;

  /// Text inset inside its slot: `52 - 44` on the left of the field and
  /// `94 - 88` on the right of it, per the margins above.
  static const double textPadLeft = 8;
  static const double textPadRight = 6;

  /// The right slot: a 38dp circle inset 3dp in a 44dp column.
  static const double buttonCircle = 38;

  /// The drag that arms "release to cancel". The reference computes
  /// `distCanMove` as min(35% of the width, 140dp) — ~126dp of travel on a
  /// phone, which reads as sluggish next to the rest of the gesture; we keep
  /// a fixed, shorter pull on purpose.
  static const double cancelSlide = 64;

  /// Recording row: 10dp dot (`RecordDot`, `dp(5)` radius) ramping 0→1 over
  /// 600ms, a 28dp slot for it, and 15dp text.
  static const double recordDotSize = 10;
  static const double recordDotSlot = 28;
  static const double recordFontSize = 15;
  static const double recordLeftPad = 13;
  static const Duration dotBlink = Duration(milliseconds: 600);
}

enum AttachmentAction { image, file, location, paste }

/// Desktop attachment card: a roomy icon list that still reads every colour
/// from the active Material scheme, including Material You dynamic colour.
class _AttachMenu {
  const _AttachMenu._();

  static const double radius = AppDimens.menuRadius;
  static const EdgeInsets cardPadding = EdgeInsets.symmetric(vertical: 6);
  static const EdgeInsets rowPadding = EdgeInsets.symmetric(
    horizontal: 18,
    vertical: 8,
  );
  static const double rowHeight = 40;
  static const double iconSize = 22;
  static const double iconGap = 14;
  static const double minWidth = 176;
  static const double maxWidth = 300;

  static TextStyle labelStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium ?? const TextStyle();

  static double widthFor(BuildContext context, Iterable<String> labels) {
    final style = labelStyle(context);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    var widest = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textScaler: scaler,
        textDirection: direction,
        maxLines: 1,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    final required = rowPadding.horizontal + iconSize + iconGap + widest;
    return required.clamp(minWidth, maxWidth);
  }
}

List<AppMenuEntry<AttachmentAction>> _attachmentEntries(AppLocalizations l) => [
  AppMenuEntry(
    value: AttachmentAction.image,
    icon: Icons.photo_library_outlined,
    label: l.images,
  ),
  AppMenuEntry(
    value: AttachmentAction.file,
    icon: Icons.attach_file,
    label: l.files,
  ),
  AppMenuEntry(
    value: AttachmentAction.location,
    icon: Icons.location_on_outlined,
    label: l.location,
  ),
  AppMenuEntry(
    value: AttachmentAction.paste,
    icon: Icons.paste,
    label: l.pasteAttachment,
  ),
];

/// Bottom input bar: smiley, text, paperclip, and send-or-mic — or the
/// recording row while the mic is held (Telegram `ChatActivityEnterView`).
class ChatInputBar extends ConsumerStatefulWidget {
  const ChatInputBar({
    super.key,
    this.desktop = false,
    this.availableHeight,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onSend,
    this.sendPhase = ComposerSendPhase.idle,
    this.onSchedule,
    required this.onAttach,
    this.onPaste,
    required this.onVoice,
    required this.onStickers,
    required this.stickersOpen,
    required this.attachEnabled,
    this.onEditLast,
    this.onReplyCycle,
    this.onEscape,
  });

  // One tonal step above the side panes, below the reply preview.
  static Color desktopSurfaceColor(ColorScheme scheme) =>
      scheme.surfaceContainer;

  final bool desktop;

  /// Window height excluding the keyboard and open sticker panel.
  final double? availableHeight;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;
  final ComposerSendPhase sendPhase;
  final VoidCallback? onSchedule;
  final ValueChanged<AttachmentAction> onAttach;
  final VoidCallback? onPaste;
  final Future<void> Function(VoiceClip clip) onVoice;

  /// Opens or closes the sticker panel under the composer.
  final VoidCallback onStickers;

  final bool stickersOpen;

  /// False when the server has no XEP-0363 — attach/mic stay muted.
  final bool attachEnabled;

  /// Telegram Desktop: Up on an empty composer edits the last sent message.
  final VoidCallback? onEditLast;

  /// Ctrl+Up / Ctrl+Down while composing cycles the reply target. -1 moves to
  /// an older message, +1 to a newer one (and clears past the newest).
  final ValueChanged<int>? onReplyCycle;

  /// Escape while the desktop composer is focused: dismiss reply/edit/panels.
  final VoidCallback? onEscape;

  @override
  ConsumerState<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends ConsumerState<ChatInputBar>
    with SingleTickerProviderStateMixin {
  late final _attachMenu = GlobalKey<_DesktopAttachMenuState>();

  bool get _busy => widget.sendPhase != ComposerSendPhase.idle;
  bool get _showProgress =>
      _busy && widget.sendPhase != ComposerSendPhase.handoff;
  bool get _canAttach => widget.attachEnabled && !_busy;
  String _attachLabel(AppLocalizations l) =>
      widget.attachEnabled ? l.attachFile : l.httpUploadUnavailable;

  Future<void> _pickAttachment(BuildContext anchor) async {
    final onAttach = widget.onAttach;
    final l = context.l10n;
    final entry = await pickOption(
      anchor,
      title: l.attachFile,
      options: _attachmentEntries(l),
      leading: (entry) => Icon(entry.icon),
      label: (entry) => entry.label,
    );
    if (mounted && widget.attachEnabled && entry != null) onAttach(entry.value);
  }

  /// Created on the first recording attempt: constructing [VoiceRecorder]
  /// opens a platform channel (the `record` plugin), which a chat screen that
  /// never records should not pay for.
  VoiceRecorder? _recorder;
  var _recording = false;
  var _cancelArmed = false;
  var _starting = false;

  /// Finger still down — used to discard if permission/start outlasts press.
  int? _micPointer;
  bool _stopping = false;
  Offset? _pointerOrigin;
  Duration _elapsed = Duration.zero;
  Timer? _tick;

  /// `RecordDot` blink: 600ms each way, and only while recording.
  late final AnimationController _dotBlink = AnimationController(
    vsync: this,
    duration: _EnterView.dotBlink,
    value: 1,
  );

  @override
  void dispose() {
    _releaseMic();
    _tick?.cancel();
    _dotBlink.dispose();
    final recorder = _recorder;
    recorder?.cancelStart();
    if (!_starting && !_stopping && recorder != null) {
      final wasRecording = _recording;
      unawaited(
        recorder.dispose().whenComplete(() {
          if (wasRecording) calls.recording = false;
        }),
      );
    }
    super.dispose();
  }

  void _startTick(VoiceRecorder recorder) {
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      setState(() => _elapsed = recorder.elapsed);
    });
  }

  bool get _holdingMic => mounted && _micPointer != null;

  // The text field leaves the tree during recording. Intercept Escape only
  // while the mic is held, including permission and device startup.
  KeyEventResult _recordKey(KeyEvent event) {
    if (!_holdingMic ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    unawaited(_endRecord(send: false));
    return KeyEventResult.handled;
  }

  void _releaseMic() {
    if (_micPointer == null) return;
    FocusManager.instance.removeEarlyKeyEventHandler(_recordKey);
    _micPointer = null;
    _pointerOrigin = null;
  }

  Future<void> _beginRecord(PointerDownEvent event) async {
    if (_busy || event.buttons != kPrimaryButton) return;
    if (_micPointer != null || _starting || _recording || _stopping) return;
    if (calls.current != null || calls.recording) return;
    final l10n = context.l10n;
    final notices = AppNotice.of(context);
    if (!widget.attachEnabled) {
      notices.error(l10n.httpUploadUnavailable);
      return;
    }
    _micPointer = event.pointer;
    if (widget.desktop) {
      FocusManager.instance.addEarlyKeyEventHandler(_recordKey);
    } else {
      _pointerOrigin = event.position;
    }
    _starting = true;
    calls.recording = true;
    final recorder = _recorder ??= VoiceRecorder();
    try {
      final ok = await recorder.ensurePermission();
      if (!_holdingMic) return;
      if (!ok) {
        notices.error(l10n.voicePermissionDenied);
        return;
      }
      final probe = await VoiceRecorder.probeSystemMicMute();
      if (!_holdingMic) return;
      if (probe.missingCli.isNotEmpty) {
        notices.warning(l10n.linuxCliMissing(probe.missingCli.join(', ')));
      }
      if (probe.muted == true) {
        notices.warning(l10n.voiceMicMuted);
        return;
      }
      await recorder.start();
      if (!_holdingMic) {
        await recorder.stop(send: false);
        return;
      }
      HapticFeedback.lightImpact();
      setState(() {
        _recording = true;
        _cancelArmed = false;
        _elapsed = Duration.zero;
      });
      _dotBlink.repeat(reverse: true);
      _startTick(recorder);
    } on MissingLinuxCli catch (e) {
      if (_holdingMic) notices.error(l10n.linuxCliMissing(e.toolsJoined));
    } catch (_) {
      if (_holdingMic) notices.error(l10n.voiceRecordingFailed);
    } finally {
      if (!mounted) await recorder.dispose();
      _starting = false;
      if (!_recording) {
        _releaseMic();
        calls.recording = false;
      }
    }
  }

  Future<void> _endRecord({required bool send}) async {
    _releaseMic();
    if (!_recording) {
      _recorder?.cancelStart();
      return;
    }
    final recorder = _recorder!;
    _tick?.cancel();
    _stopping = true;
    VoiceClip? clip;
    var failed = false;
    try {
      clip = await recorder.stop(send: send);
    } catch (_) {
      failed = true;
    } finally {
      _stopping = false;
      calls.recording = false;
      if (!mounted) await recorder.dispose();
    }
    if (!mounted) return;
    _dotBlink
      ..stop()
      ..value = 1;
    setState(() {
      _recording = false;
      _cancelArmed = false;
      _elapsed = Duration.zero;
    });
    if (!send) return;
    if (clip == null) {
      if (failed) {
        AppNotice.of(context).error(context.l10n.voiceRecordingFailed);
      } else {
        AppNotice.of(context).warning(context.l10n.voiceTooShort);
      }
      return;
    }
    HapticFeedback.selectionClick();
    await widget.onVoice(clip);
  }

  void _onMicPointerMove(PointerMoveEvent e) {
    if (e.pointer != _micPointer || !_recording || _pointerOrigin == null) {
      return;
    }
    final dx = e.position.dx - _pointerOrigin!.dx;
    final armed = dx <= -_EnterView.cancelSlide;
    if (armed != _cancelArmed) {
      setState(() => _cancelArmed = armed);
      if (armed) HapticFeedback.selectionClick();
    }
  }

  void _onMicPointerUp(PointerUpEvent e) {
    if (e.pointer != _micPointer) return;
    unawaited(_endRecord(send: !_cancelArmed));
  }

  void _onMicPointerCancel(PointerCancelEvent e) {
    if (e.pointer != _micPointer) return;
    unawaited(_endRecord(send: false));
  }

  String _formatElapsed(Duration d) {
    final total = d.inSeconds;
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// Composer glyphs sit on the secondary ink role so they stay readable on
  /// the translucent glass without competing with message text.
  Color _glyphColor(AppColors tg) => tg.textSecondary;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.controller,
      builder: (context, value, _) {
        final hasText = value.text.trim().isNotEmpty;
        if (widget.desktop) return _desktopComposer(tg, l10n, hasText);
        final scheme = Theme.of(context).colorScheme;
        final glassFill = chatBarGlassFill(scheme);
        return Padding(
          // The island: 7dp in from the sides, 9dp above the system inset.
          padding: const EdgeInsets.fromLTRB(
            _EnterView.islandMargin,
            0,
            _EnterView.islandMargin,
            _EnterView.islandBottom,
          ),
          child: GlassPanel(
            radius: AppDimens.chatGlassRadius,
            fill: glassFill,
            shadow: true,
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                // `textFieldContainer.setPadding(0, dp(1), 0, 0)`.
                padding: const EdgeInsets.only(top: 1),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (!_recording)
                      _glyphButton(
                        tg,
                        icon: widget.stickersOpen
                            ? Icons.keyboard_outlined
                            : Icons.emoji_emotions_outlined,
                        size: _EnterView.emojiGlyph,
                        tooltip: l10n.stickers,
                        onTap: widget.onStickers,
                      ),
                    Expanded(
                      child: _recording
                          ? _recordStatus(tg, l10n)
                          : _field(tg, l10n),
                    ),
                    if (!_recording)
                      Builder(
                        builder: (anchor) => _glyphButton(
                          tg,
                          icon: Icons.attach_file,
                          tooltip: _attachLabel(l10n),
                          onTap: _canAttach
                              ? () => _pickAttachment(anchor)
                              : null,
                        ),
                      ),
                    if (!_recording)
                      (hasText || _showProgress)
                          ? KeyedSubtree(
                              key: const ValueKey('send'),
                              child: _sendButton(l10n),
                            )
                          : KeyedSubtree(
                              key: const ValueKey('microphone'),
                              child: _endSlot(tg, l10n),
                            )
                    else
                      _endSlot(tg, l10n),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// A continuous desktop surface separates the controls from the wallpaper.
  Widget _desktopComposer(AppColors tg, AppLocalizations l, bool hasText) {
    final scheme = Theme.of(context).colorScheme;
    final canSend = hasText && !_busy;
    return Material(
      key: const ValueKey('desktop-composer-bar'),
      color: ChatInputBar.desktopSurfaceColor(scheme),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (!_recording)
                  _DesktopAttachMenu(
                    key: _attachMenu,
                    tooltip: _attachLabel(l),
                    onAttach: _canAttach ? widget.onAttach : null,
                  ),
                if (_recording)
                  Expanded(child: _recordStatus(tg, l))
                else
                  const Spacer(),
                if (!_recording) ...[
                  _DesktopTool(
                    tooltip: l.stickers,
                    icon: widget.stickersOpen
                        ? Icons.keyboard_outlined
                        : Icons.emoji_emotions_outlined,
                    onPressed: widget.onStickers,
                  ),
                  _DesktopTool(
                    tooltip: l.scheduleMessage,
                    icon: Icons.schedule,
                    onPressed: canSend ? widget.onSchedule : null,
                  ),
                ],
                KeyedSubtree(
                  key: const ValueKey('desktop-mic'),
                  child: _endSlot(tg, l),
                ),
              ],
            ),
            if (!_recording)
              ListenableBuilder(
                listenable: widget.focusNode,
                builder: (context, child) => InputDecorator(
                  key: const ValueKey('desktop-composer-field'),
                  isFocused: widget.focusNode.hasFocus,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: scheme.surfaceContainerHigh,
                    isDense: true,
                    // The outline adds 4 dp horizontally. The button slot
                    // adds another 2 dp on each side of the circle.
                    visualDensity: VisualDensity.standard,
                    contentPadding: const EdgeInsetsDirectional.only(
                      start: 12,
                      top: 4,
                      bottom: 4,
                    ),
                  ),
                  child: child,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: widget.focusNode.requestFocus,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: _EnterView.desktopToolSize,
                          ),
                          child: Center(heightFactor: 1, child: _field(tg, l)),
                        ),
                      ),
                    ),
                    _sendButton(l, hasText: hasText),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Rippled 44dp icon slot (`emojiButton` / `attachButton`). [tile] adds the
  /// smiley's rounded `key_listSelector` background, which is what makes it
  /// read as a button rather than a bare glyph.
  Widget _glyphButton(
    AppColors tg, {
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
    double size = _EnterView.glyph,
  }) {
    final glyph = Icon(
      icon,
      size: size,
      color: onTap == null
          ? tg.textSecondary.withValues(alpha: 0.5)
          : _glyphColor(tg),
    );
    return SizedBox(
      width: _EnterView.height,
      height: _EnterView.height,
      child: Tooltip(
        message: tooltip,
        child: InkResponse(
          onTap: onTap,
          radius: 20,
          child: Center(child: glyph),
        ),
      ),
    );
  }

  void _sendFromShortcut() {
    if (_busy || widget.controller.text.trim().isEmpty) return;
    widget.onSend();
  }

  Widget _field(AppColors tg, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final baseStyle = widget.desktop
        ? (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14))
              .copyWith(height: 18 / 14)
        : const TextStyle(fontSize: _EnterView.fontSize, height: 1.35);
    final fontSize = baseStyle.fontSize ?? _EnterView.fontSize;
    final height = widget.availableHeight ?? MediaQuery.sizeOf(context).height;
    // Reserve most of a short viewport for the transcript. Longer drafts scroll.
    final lineHeight = MediaQuery.textScalerOf(context).scale(fontSize) * 1.5;
    final maxLines = (height / 3 / lineHeight).floor().clamp(
      1,
      _EnterView.maxLines,
    );
    // The 36 dp button slot fits two 18 dp lines. Center a single line
    // in that space and let larger text or longer drafts grow naturally.
    final field = TextField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      minLines: 1,
      maxLines: maxLines,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      textAlignVertical: TextAlignVertical.center,
      onChanged: widget.onChanged,
      cursorColor: widget.desktop ? scheme.primary : tg.accent,
      cursorWidth: 2,
      cursorRadius: const Radius.circular(1),
      style: baseStyle.copyWith(
        color: widget.desktop ? scheme.onSurface : tg.textPrimary,
      ),
      decoration: InputDecoration(
        isDense: true,
        // The desktop bar and mobile glass panel own the fill.
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        hintText: l10n.messageComposerHint,
        hintStyle: baseStyle.copyWith(
          color: widget.desktop ? scheme.onSurfaceVariant : tg.textSecondary,
        ),
        constraints: widget.desktop
            ? null
            : const BoxConstraints(minHeight: _EnterView.height),
        contentPadding: widget.desktop
            ? const EdgeInsetsDirectional.only(end: 4)
            : const EdgeInsets.fromLTRB(
                _EnterView.textPadLeft,
                10,
                _EnterView.textPadRight,
                10,
              ),
      ),
    );
    if (!AppLayout.isDesktop) return field;

    // Telegram Desktop keys: configurable Enter/Ctrl+Enter send, Shift+Enter
    // newline, Ctrl+O attach, Up edits the last sent message, Ctrl+Up/Down
    // cycles the reply target and Escape dismisses the active composer state.
    final sendWithEnter = ref.watch(sendWithEnterProvider);
    return CallbackShortcuts(
      bindings: {
        if (widget.onPaste case final paste?) ...{
          const SingleActivator(LogicalKeyboardKey.keyV, control: true): paste,
          const SingleActivator(LogicalKeyboardKey.keyV, meta: true): paste,
        },
        if (sendWithEnter)
          const SingleActivator(LogicalKeyboardKey.enter): _sendFromShortcut,
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _sendFromShortcut,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true):
            _sendFromShortcut,
        const SingleActivator(LogicalKeyboardKey.escape): ?widget.onEscape,
        if (_canAttach)
          const SingleActivator(LogicalKeyboardKey.keyO, control: true): () =>
              _attachMenu.currentState?.open(),
        if (widget.controller.text.isEmpty)
          const SingleActivator(LogicalKeyboardKey.arrowUp): ?widget.onEditLast,
        if (widget.onReplyCycle case final cycle?) ...{
          const SingleActivator(
            LogicalKeyboardKey.arrowUp,
            control: true,
          ): () =>
              cycle(-1),
          const SingleActivator(
            LogicalKeyboardKey.arrowDown,
            control: true,
          ): () =>
              cycle(1),
        },
      },
      child: field,
    );
  }

  /// Lay the hint out in the space left by the scaled timer.
  Widget _recordStatus(AppColors tg, AppLocalizations l10n) {
    final hintColor = _cancelArmed ? tg.accent : tg.textSecondary;
    return Container(
      constraints: const BoxConstraints(minHeight: _EnterView.height),
      padding: const EdgeInsetsDirectional.only(
        start: _EnterView.recordLeftPad,
        end: 4,
      ),
      child: Row(
        children: [
          SizedBox.square(
            dimension: _EnterView.recordDotSlot,
            child: Center(
              child: FadeTransition(
                opacity: _dotBlink,
                child: Container(
                  width: _EnterView.recordDotSize,
                  height: _EnterView.recordDotSize,
                  decoration: BoxDecoration(
                    color: tg.danger,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            _formatElapsed(_elapsed),
            style: TextStyle(
              fontSize: _EnterView.recordFontSize,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: tg.textSecondary,
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!widget.desktop)
                  Icon(Icons.chevron_left, size: 20, color: hintColor),
                Flexible(
                  child: Text(
                    widget.desktop
                        ? l10n.escapeToCancel
                        : _cancelArmed
                        ? l10n.releaseToCancel
                        : l10n.slideToCancel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: _EnterView.recordFontSize,
                      fontWeight: _cancelArmed
                          ? FontWeight.w500
                          : FontWeight.w400,
                      color: hintColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Keep a compact desktop circle inside the lower corner of the field.
  Widget _sendButton(AppLocalizations l, {bool hasText = true}) {
    final enabled = hasText && !_busy;
    final scheme = Theme.of(context).colorScheme;
    final progress = _showProgress;
    final glyphSize = widget.desktop ? 18.0 : 20.0;
    return SizedBox.square(
      dimension: widget.desktop
          ? _EnterView.desktopToolSize
          : _EnterView.height,
      child: Center(
        child: SizedBox.square(
          dimension: widget.desktop ? 32 : _EnterView.buttonCircle,
          child: Material(
            color: hasText || progress
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: .12),
            shape: const CircleBorder(),
            child: Semantics(
              button: true,
              enabled: enabled,
              label: progress ? l.preparingMessage : l.sendMessage,
              child: InkWell(
                onTap: enabled ? widget.onSend : null,
                onLongPress: enabled ? widget.onSchedule : null,
                customBorder: const CircleBorder(),
                splashColor: Colors.white24,
                highlightColor: Colors.white10,
                child: Center(
                  child: progress
                      ? SizedBox.square(
                          dimension: glyphSize,
                          child: MediaQuery.disableAnimationsOf(context)
                              ? Icon(
                                  Icons.hourglass_empty,
                                  size: glyphSize,
                                  color: scheme.onPrimary,
                                )
                              : CircularProgressIndicator(
                                  color: scheme.onPrimary,
                                  strokeWidth: 2,
                                ),
                        )
                      : Icon(
                          Icons.send,
                          size: widget.desktop ? glyphSize : _EnterView.glyph,
                          color: hasText
                              ? scheme.onPrimary
                              : scheme.onSurface.withValues(alpha: .38),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The rightmost slot while the field is empty: hold to record. Once cancel
  /// is armed it becomes the delete glyph. Without an upload slot it greys
  /// out, which is what happens when voice messages are unavailable.
  Widget _endSlot(AppColors tg, AppLocalizations l10n) {
    final enabled = _canAttach;
    final color = widget.desktop
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : _glyphColor(tg);
    final icon = Icon(
      _recording && _cancelArmed ? Icons.delete_outline : Icons.mic,
      size: widget.desktop ? _EnterView.desktopGlyph : _EnterView.glyph,
      color: enabled ? color : color.withValues(alpha: 0.5),
    );
    return SizedBox.square(
      dimension: widget.desktop
          ? _EnterView.desktopToolSize
          : _EnterView.height,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _beginRecord,
        onPointerMove: widget.desktop ? null : _onMicPointerMove,
        onPointerUp: _onMicPointerUp,
        onPointerCancel: _onMicPointerCancel,
        child: Semantics(
          button: true,
          enabled: enabled,
          label: l10n.holdToRecord,
          child: Center(child: icon),
        ),
      ),
    );
  }
}

class _DesktopTool extends StatelessWidget {
  const _DesktopTool({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    iconSize: _EnterView.desktopGlyph,
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(_EnterView.desktopToolSize),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    tooltip: tooltip,
    icon: Icon(icon),
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    onPressed: onPressed,
  );
}

/// Hover previews the menu without taking focus from a draft. A click or
/// Ctrl+O transfers focus to the menu for keyboard navigation.
class _DesktopAttachMenu extends StatefulWidget {
  const _DesktopAttachMenu({
    super.key,
    required this.tooltip,
    required this.onAttach,
  });

  final String tooltip;
  final ValueChanged<AttachmentAction>? onAttach;

  @override
  State<_DesktopAttachMenu> createState() => _DesktopAttachMenuState();
}

class _DesktopAttachMenuState extends State<_DesktopAttachMenu>
    with SingleTickerProviderStateMixin {
  final _menu = MenuController();
  final _focus = FocusScopeNode(
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  late final _animation = AnimationController(vsync: this);
  Timer? _leave;
  bool _hoverOnly = false;
  ValueChanged<AttachmentAction>? _onAttach;
  AttachmentAction? _choice;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animation
      ..duration = motionDuration(context, desktopMenuShowDuration)
      ..reverseDuration = motionDuration(context, desktopMenuHideDuration);
  }

  @override
  void didUpdateWidget(_DesktopAttachMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onAttach == null && _menu.isOpen) _menu.close();
  }

  @override
  void dispose() {
    _leave?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_escape);
    _focus.dispose();
    _animation.dispose();
    super.dispose();
  }

  KeyEventResult _escape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !(ModalRoute.isCurrentOf(context) ?? true)) {
      return KeyEventResult.ignored;
    }
    _menu.close();
    return KeyEventResult.handled;
  }

  void open({bool hover = false}) {
    _leave?.cancel();
    if (widget.onAttach == null || _choice != null) return;
    if (!_menu.isOpen) {
      // Keep the recipient from the moment the picker was opened.
      _onAttach = widget.onAttach;
      _hoverOnly = hover;
      _menu.open();
      FocusManager.instance.addEarlyKeyEventHandler(_escape);
    }
    if (!_animation.isForwardOrCompleted) _animation.forward();
    if (!hover) {
      _hoverOnly = false;
      FocusScope.of(context, createDependency: false).requestFocus(_focus);
    }
  }

  /// Clicking the paperclip while the menu is open confirms its Files entry,
  /// so a second click opens the file picker directly instead of only moving
  /// focus into the menu.
  void _activate() {
    if (_menu.isOpen && _animation.isForwardOrCompleted) {
      _select(AttachmentAction.file);
      return;
    }
    open();
  }

  void _select(AttachmentAction action) {
    if (!_menu.isOpen || !_animation.isForwardOrCompleted || _choice != null) {
      return;
    }
    _choice = action;
    _menu.close();
  }

  void _onEnter(PointerEnterEvent event) {
    if (event.kind == PointerDeviceKind.mouse && event.buttons == 0) {
      open(hover: true);
    }
  }

  void _onExit(PointerExitEvent event) {
    if (!_hoverOnly || !_menu.isOpen) return;
    // Allow travel across the gap between the paperclip and the card.
    _leave?.cancel();
    _leave = Timer(kMotionFast, _menu.close);
  }

  void _close(VoidCallback hide) {
    if (!_animation.isForwardOrCompleted) return;
    _leave?.cancel();
    _animation.reverse().whenComplete(() {
      hide();
      FocusManager.instance.removeEarlyKeyEventHandler(_escape);
      final choice = _choice;
      _choice = null;
      if (choice != null && widget.onAttach != null) _onAttach?.call(choice);
      _onAttach = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onAttach != null;
    return RawMenuAnchor(
      controller: _menu,
      onCloseRequested: _close,
      overlayBuilder: _overlay,
      builder: (context, menu, _) => MouseRegion(
        onEnter: _onEnter,
        onExit: _onExit,
        child: TooltipVisibility(
          visible: !menu.isOpen,
          child: _DesktopTool(
            tooltip: widget.tooltip,
            icon: Icons.attach_file,
            onPressed: enabled ? _activate : null,
          ),
        ),
      ),
    );
  }

  Widget _overlay(BuildContext context, RawMenuOverlayInfo info) {
    final entries = _attachmentEntries(context.l10n);
    final width = _AttachMenu.widthFor(
      context,
      entries.map((entry) => entry.label),
    );
    return AnchoredPanel(
      anchor: info.anchorRect,
      animation: _animation,
      showTip: false,
      card: false,
      gap: 5,
      width: width,
      revealBuilder: (_, alignment, child) => MouseRegion(
        onEnter: _onEnter,
        onExit: _onExit,
        child: PanelMenuReveal(
          animation: _animation,
          desktop: true,
          alignment: alignment,
          cornerRadius: _AttachMenu.radius,
          shadow: false,
          child: child,
        ),
      ),
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _menu.close(),
        child: FocusScope(
          node: _focus,
          child: AppMenuCard(
            cornerRadius: _AttachMenu.radius,
            padding: _AttachMenu.cardPadding,
            shadow: true,
            child: SingleChildScrollView(
              primary: false,
              child: _AttachmentMenuList(entries: entries, onSelected: _select),
            ),
          ),
        ),
      ),
    );
  }
}

class _AttachmentMenuList extends StatelessWidget {
  const _AttachmentMenuList({required this.entries, required this.onSelected});

  final List<AppMenuEntry<AttachmentAction>> entries;
  final ValueChanged<AttachmentAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = _AttachMenu.labelStyle(context);
    final hover = scheme.onSurface.withValues(alpha: 0.06);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in entries)
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => onSelected(entry.value),
              hoverColor: hover,
              highlightColor: hover,
              splashColor: hover,
              focusColor: scheme.primary.withValues(alpha: 0.10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: _AttachMenu.rowHeight,
                ),
                child: Padding(
                  padding: _AttachMenu.rowPadding,
                  child: Row(
                    children: [
                      if (entry.icon case final icon?) ...[
                        Icon(
                          icon,
                          size: _AttachMenu.iconSize,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: _AttachMenu.iconGap),
                      ],
                      Expanded(
                        child: Text(
                          entry.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style.copyWith(color: scheme.onSurface),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
