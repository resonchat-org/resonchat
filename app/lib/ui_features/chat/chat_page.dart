// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chat page. Layout and interactions follow Telegram for Android's
// `ChatActivity` (GPL-2.0-or-later), translated to Flutter.

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/batch_submission.dart';
import 'package:resonchat/account/delivery_adapter.dart' show SubmissionFailure;
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/platform/shared_files.dart';
import 'package:resonchat/platform/voice_recorder.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/xmpp/muc/occupant_nick.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/state/chat_preferences.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/translatable_text.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/external_input.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';
import 'package:resonchat/ui_features/chat/actions/message_actions.dart';
import 'package:resonchat/ui_features/chat/actions/message_selection.dart';
import 'package:resonchat/ui_features/chat/actions/pinned_sheet.dart';
import 'package:resonchat/ui_features/chat/actions/tracking_dialog.dart';
import 'package:resonchat/ui_features/chat/appearance/chat_wallpaper.dart';
import 'package:resonchat/ui_features/chat/chat_translations.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/chat/composer/chat_composer.dart';
import 'package:resonchat/ui_features/chat/composer/chat_composer_panel.dart';
import 'package:resonchat/ui_features/chat/composer/chat_input_bar.dart';
import 'package:resonchat/ui_features/chat/composer/chat_nicks.dart';
import 'package:resonchat/ui_features/chat/composer/conference_mention.dart';
import 'package:resonchat/ui_features/chat/emoji/reaction_recents.dart';
import 'package:resonchat/ui_features/chat/layout/chat_banners.dart';
import 'package:resonchat/ui_features/chat/layout/chat_header.dart';
import 'package:resonchat/ui_features/chat/layout/chat_topic_banner.dart';
import 'package:resonchat/ui_features/chat/layout/chat_translation_banner.dart';
import 'package:resonchat/ui_features/chat/layout/desktop_chat.dart';
import 'package:resonchat/ui_features/chat/layout/mobile_chat_layout.dart';
import 'package:resonchat/ui_features/chat/location/location_input_dialog.dart';
import 'package:resonchat/ui_features/chat/matrix/event_context.dart';
import 'package:resonchat/ui_features/chat/matrix/message_actions.dart';
import 'package:resonchat/ui_features/chat/media/attachment_preview.dart';
import 'package:resonchat/ui_features/chat/media/media_viewer_page.dart';
import 'package:resonchat/ui_features/chat/media/photo_editor.dart';
import 'package:resonchat/ui_features/chat/media/voice_playback.dart';
import 'package:resonchat/ui_features/chat/media/voice_preview.dart';
import 'package:resonchat/ui_features/chat/message/message_details.dart';
import 'package:resonchat/ui_features/chat/message/quoted_transcript.dart';
import 'package:resonchat/ui_features/chat/stickers/message_sticker_actions.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_album_dialogs.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_panel.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_message_list.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_scroll.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_transcript.dart';
import 'package:resonchat/ui_features/chat/timeline/transcript_rows.dart';
import 'package:resonchat/ui_features/chat/xmpp/chat_actions.dart';
import 'package:resonchat/ui_features/chats/batch_review.dart';
import 'package:resonchat/ui_features/chats/chats_viewmodel.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';
import 'package:resonchat/ui_features/chats/search.dart';
import 'package:resonchat/ui_features/chats/unread.dart';
import 'package:resonchat/ui_features/profile/conversation_profile.dart';
import 'package:resonchat/ui_features/room/join_room_sheet.dart';
import 'package:resonchat/ui_features/security/xmpp/track_dialogs.dart';
import 'package:resonchat/ui_features/settings/automation_page.dart';

class ChatPage extends StatelessWidget {
  ChatPage(this.selection) : super(key: ValueKey(selection.chatKey));

  final OpenChatArgs selection;

  @override
  Widget build(BuildContext context) {
    final page = _ChatContent(selection);
    return AppLayout.isDesktop ? NoticePane.withOutlet(child: page) : page;
  }
}

class _ChatContent extends ConsumerStatefulWidget {
  const _ChatContent(this.selection);
  final OpenChatArgs selection;
  String get chatJid => selection.chatKey;

  @override
  ConsumerState<_ChatContent> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<_ChatContent>
    with WidgetsBindingObserver {
  /// Peer bare JID for XMPP (not the opaque [ChatRef.key]).
  ChatRef get _chatRef => ChatRef.tryParse(widget.chatJid)!;
  String get _peerJid => _chatRef.conversationId;

  /// Domain logic and UI state live in the view model; this State keeps only
  /// what needs a `BuildContext` or a widget controller.
  late ChatViewModel _vm;
  final _input = ChatComposer();
  late final _scroll = TranscriptScrollController(
    onManualScroll: () {
      _didInitialScroll = true;
      _followNewest = false;
      if (!_vm.isMatrix) _scheduleReadCheck();
      if (_returnOffset != null) setState(() => _returnOffset = null);
    },
    onOlder: () => unawaited(_maybeLoadOlder()),
  );
  final _focus = FocusNode();
  var _stickersOpen = false;
  bool? _nextAsImage;
  Stream<List<StickerPackRecord>>? _stickerPacks;

  /// Avatar-tap @-mentions (Conversations `highlightInConference`).
  final _mentions = ConferenceMentionSession();

  bool _atBottom = true;

  /// Nagram page-down memory: where the reader was before an explicit jump to
  /// a pinned message, search hit or reply.
  double? _returnOffset;

  /// The next appended row must pull the transcript down even if the user had
  /// scrolled up: they just sent it, and a sent bubble the user cannot see is
  /// indistinguishable from a failed send.
  ///
  /// Set before a send starts. The row is inserted into the database after the
  /// track resolves, so the old "scroll after the next frame" ran before the
  /// bubble existed and stopped at the previous bottom.
  bool _followNewest = false;

  /// Newest row already marked read while this page is open. A scroll tick or
  /// a rebuild must not write the same marker again; the id changes only when
  /// something new actually arrived (or we sent it).
  ChatMessage? _lastReadMessage;
  ChatMessage? _renderedLatest;

  /// A local read update is in flight. New messages that land during it are
  /// picked up by the completion callback instead of racing the marker.
  bool _markingRead = false;
  bool _readScheduled = false;
  bool _active = true;
  final _mobileComposer = GlobalKey();
  final _mobileBanners = GlobalKey();

  /// Older MAM page in flight. The list draws a spinner above the oldest row.
  bool _loadingOlder = false;

  /// The archive reported nothing older than what we already hold.
  bool _olderExhausted = false;

  /// RSM `<first/>` from the last older-page, when that page added no row.
  String? _olderCursor;

  /// The same ordered rows used by the list, including thread filtering.
  Transcript? _transcript;

  /// Key on the unread divider, so the jump button can scroll to exactly it.
  ///
  /// On the divider rather than on the first unread message: the divider is
  /// already in the right place, it exists exactly once, and scrolling to a row
  /// by index means guessing a pixel offset from a row height that depends on
  /// the text inside every row.
  final _unreadDividerKey = GlobalKey();

  /// Key attached to the search-focus message row.
  final _focusMessageKey = GlobalKey();

  /// Initially from the route, then updated by search or a reply jump.
  String? _focusMessageAnchor;

  /// Brief monocles-style flash after jumping from a reply card.
  String? _replyHighlightAnchor;

  bool get _showRoomActivity => !_lockThread && _ui.isGroup;

  bool get _showCallHistory =>
      !_lockThread && (!_ui.isGroup || _vm.xmpp == null);

  /// A null focus targets the first unread divider.
  void _jumpToRow({String? focus, bool animate = true}) {
    _scroll.scrollToRow(
      key: focus == null ? _unreadDividerKey : _focusMessageKey,
      locate: () => _transcript?.locate(focus) ?? (index: null, count: 0),
      animate: animate && !MediaQuery.disableAnimationsOf(context),
      onDone: _positioned,
    );
  }

  /// Opens the origin conversation of a XEP-0297 forward.
  ///
  /// Portrait and landscape both go through [openChat] (no stacked full-page
  /// chat in column mode). 1:1 opens without a message focus — private chats
  /// have no shared room stanza-id. Group opens/joins and focuses [roomStanzaId].
  Future<void> _openForwardOrigin(
    String jid, {
    String roomStanzaId = '',
  }) async {
    if (jid.trim().isEmpty) return;
    final mucId = roomStanzaId.trim();
    // Same room already open: jump in place when we have a room stanza-id.
    if (jid == _peerJid) {
      if (mucId.isNotEmpty) {
        _jumpToReply(mucId);
      } else if (mounted) {
        AppNotice.of(context).error(context.l10n.replyTargetNotFound);
      }
      return;
    }
    final accountId = _chatRef.accountId;
    final result = await ref
        .read(chatsViewModelProvider.notifier)
        .startChat(jid, accountId: accountId);
    if (!mounted) return;
    final l10n = context.l10n;
    if (result.isRoom) {
      if (result.chatKey != null) {
        openChat(
          context,
          result.chatKey!,
          focusMessageAnchor: mucId.isEmpty ? null : mucId,
        );
        return;
      }
      await showJoinRoomSheet(
        context,
        initialRoomJid: result.roomId ?? jid,
        accountId: accountId,
      );
      return;
    }
    if (result.invalidAddress || result.chatKey == null) {
      AppNotice.of(context).error(l10n.cannotOpenForwardChat);
      return;
    }
    // 1:1 — open only; never claim we can scroll to a private-message id.
    openChat(context, result.chatKey!);
  }

  /// Both protocol IDs and local row anchors can identify a quoted message.
  void _jumpToReply(String anchor) {
    final found = _transcript?.messageForFocus(anchor);
    if (found == null) {
      if (!mounted) return;
      AppNotice.of(context).error(context.l10n.replyTargetNotFound);
      return;
    }
    _focusAndScrollTo(found);
  }

  /// Highlights [found] and scrolls to it (index jump, then key refine).
  ///
  /// Uses [unreadAnchorOf] so the list key matches even when [found] was
  /// looked up by room stanza-id.
  void _focusAndScrollTo(ChatMessage found, {bool animate = true}) {
    if (_didInitialScroll) _returnOffset = _scroll.readingOffset;
    if (_lockThread &&
        found.threadId != _currentThreadId &&
        !(_vm.isMatrix && found.eventId == _currentThreadId)) {
      _unlockThread();
    }
    final anchor = unreadAnchorOf(found);
    setState(() {
      _didInitialScroll = true;
      _focusMessageAnchor = anchor;
      _replyHighlightAnchor = anchor;
    });
    // scrollToRow already waits for layout. Register the jump now so a
    // gesture before that frame can cancel it.
    _jumpToRow(focus: anchor, animate: animate);
    Future<void>.delayed(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      if (_replyHighlightAnchor == anchor) {
        setState(() => _replyHighlightAnchor = null);
      }
    });
  }

  Future<void> _openInChatSearch() async {
    final hit = await AppNavigator.of(context)
        .openSearch(chatJid: widget.chatJid);
    if (!mounted || hit == null) return;
    if (hit.chatKey != widget.chatJid) {
      openChat(context, hit.chatKey, focusMessageAnchor: hit.messageAnchor);
      return;
    }
    await _jumpToHit(hit);
  }

  Future<void> _jumpToHit(SearchHit hit) async {
    final found = _transcript?.messageForFocus(hit.messageAnchor);
    if (found != null) {
      _focusAndScrollTo(found);
      return;
    }
    await _missingFocus(hit.messageAnchor);
  }

  Future<void> _missingFocus(String anchor) async {
    final matrix = _vm.matrixTimeline;
    if (matrix != null) {
      await showEventContext(context, matrix, anchor);
    } else {
      AppNotice.of(context).error(context.l10n.replyTargetNotFound);
    }
  }

  /// A file drag is over this chat. The overlay is the only thing shown then.
  bool _draggingFile = false;

  /// True after the first open has positioned the transcript.
  ///
  /// Priority: search focus → unread divider → latest message.
  bool _didInitialScroll = false;

  /// Prevents [build] from stacking many [_ensureInitialScroll] post-frames.
  bool _initialScrollScheduled = false;

  /// The editor replaces, but does not retarget, the underlying composer.
  /// Keep its own destination even if the transcript is rebuilt mid-edit.
  ({String id, String body, RoomRecipient? recipient})? _editing;

  late final ChatTranslations _translations;
  Map<String, BubbleTranslation> _incomingTranslations = const {};
  bool _translationScheduled = false;
  Timer? _scrollIdle;

  /// Front reaction row, most recent first. Loaded from prefs and updated
  /// whenever an emoji is picked from the full palette.
  List<String> _quickReactions = kQuickReactions;

  int _menuRequest = 0;

  /// The message being replied to: its id, its text, and who wrote it.
  ///
  /// Held as three values rather than a row because the transcript rebuilds
  /// underneath the composer, and a reply composer pointing at a row it no
  /// longer holds would quote nothing.
  ({String id, String body, String author})? _replyingTo;

  /// Composer / filter thread (monocles `Conversation.thread` / `lockThread`).
  String _currentThreadId = '';
  String _currentThreadParent = '';
  bool _lockThread = false;
  bool _userSelectedThread = false;

  /// Stanza ids currently selected, in selection order.
  ///
  /// An ordered set rather than a bool per message because the order the user
  /// picked them in is the order they are forwarded in, and "select five
  /// messages and get them shuffled" is its own bug.
  final _selection = <String>[];

  bool get _selectionMode => _selection.isNotEmpty;

  /// UI state owned by the view model (group/MUC, typing, advice, sending…).
  ChatUiState get _ui => ref.read(chatViewModelProvider(widget.chatJid));

  @override
  void initState() {
    super.initState();
    // Own the open-chat focus so clearing the column provider does not drop it.
    _focusMessageAnchor = widget.selection.focusMessageAnchor;
    _applySelectedThread();
    _scroll.addListener(_onScroll);
    _focus.addListener(_onComposerFocus);
    _bindViewModel();
    _translations = ref.read(chatTranslationsProvider(widget.chatJid));
    sharedDraft.addListener(_checkShare);
    _checkShare();
    // A missing history hint leaves the first pull eligible to try again.
    _loadOlderExhausted().ignore();
    unawaited(_restoreQuickReactions());
    HardwareKeyboard.instance.addHandler(_onSelectionHardwareKey);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateThreadFromLastMessage();
    });
  }

  void _applySelectedThread() {
    final id = widget.selection.threadId?.trim() ?? '';
    if (id.isEmpty) return;
    _currentThreadId = id;
    _currentThreadParent = '';
    _userSelectedThread = true;
    _lockThread = widget.selection.lockThread;
  }

  /// Desktop selection shortcuts also work when the action-mode header has
  /// focus (no focused text field or descendant in this state).
  bool _onSelectionHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        !_selectionMode ||
        !mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return false;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.escape) {
      dismissActiveMessageMenu();
      _clearSelection();
      return true;
    }
    if ((keyboard.isControlPressed || keyboard.isMetaPressed) &&
        key == LogicalKeyboardKey.keyC) {
      dismissActiveMessageMenu();
      unawaited(_copySelectedMessages());
      return true;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      dismissActiveMessageMenu();
      unawaited(_deleteSelection());
      return true;
    }
    return false;
  }

  void _clearShadeForOpenChat() {
    final chatRef = ChatRef.tryParse(widget.chatJid);
    if (chatRef == null) return;
    unawaited(
      AppNotifications.instance.cancelChat(
        accountId: chatRef.accountId,
        chatJid: chatRef.conversationId,
      ),
    );
  }

  /// Attaches to the view model for [_ChatContent.chatJid].
  void _bindViewModel() {
    _vm = ref.read(chatViewModelProvider(widget.chatJid).notifier);
    if (_lockThread) {
      unawaited(_vm.matrixTimeline?.loadThread(_currentThreadId));
    }
    _draftReady = _restoreDraft(_vm);
    _stickerPacks = _vm.watchStickerPacks();
  }

  @override
  void didUpdateWidget(_ChatContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selection = widget.selection;
    if (identical(selection, oldWidget.selection)) return;
    // A profile or search result can target the already mounted chat.
    // Reapply explicit requests, even when the same hit is chosen twice.
    if (selection.threadId?.trim().isNotEmpty == true) {
      _applySelectedThread();
      if (_lockThread) {
        if (_vm.isMatrix) _replyingTo = null;
        unawaited(_vm.matrixTimeline?.loadThread(_currentThreadId));
      }
    }
    final anchor = selection.focusMessageAnchor;
    if (anchor == null) return;
    final isCurrent = _scroll.beginJump();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !isCurrent() || !identical(selection, widget.selection)) {
        return;
      }
      final found = _transcript?.messageForFocus(anchor);
      if (found != null) {
        _focusAndScrollTo(found);
        return;
      }
      // Messages may still be loading.
      setState(() {
        _didInitialScroll = false;
        _initialScrollScheduled = false;
        _focusMessageAnchor = anchor;
        _replyHighlightAnchor = anchor;
      });
    });
  }

  @override
  void activate() {
    super.activate();
    _active = true;
  }

  @override
  void deactivate() {
    _active = false;
    _translations.pause();
    accountHub.visibility.hide(widget.chatJid);
    _visibleAtLatest = null;
    super.deactivate();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onSelectionHardwareKey);
    _scrollIdle?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _stopTyping();
    _focus.removeListener(_onComposerFocus);
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    sharedDraft.removeListener(_checkShare);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadOlderExhausted() async {
    final exhausted = await _vm.timeline.olderHistoryExhausted();
    if (mounted && exhausted) _olderExhausted = true;
  }

  void _onScroll() {
    _translations.pause();
    _scrollIdle?.cancel();
    _scrollIdle = Timer(const Duration(milliseconds: 150), () {
      _scrollIdle = null;
      _scheduleTranslations();
    });
    final atBottom = _scroll.nearLatest;
    if (atBottom != _atBottom) setState(() => _atBottom = atBottom);
    if (atBottom) _returnOffset = null;
    if (!_vm.isMatrix) {
      _scheduleReadCheck();
    } else if (atBottom) {
      unawaited(_markReadIfVisible());
    }
  }

  void _returnToPreviousPosition() {
    final offset = _returnOffset;
    setState(() => _returnOffset = null);
    _scroll.scrollToPosition(
      savedOffset: offset,
      animate: !MediaQuery.disableAnimationsOf(context),
      onDone: _positioned,
    );
  }

  void _stopTyping() {
    unawaited(_vm.publishComposerChatState(composerEmpty: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _translations.pause();
    if (state == AppLifecycleState.resumed) _scheduleTranslations();
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _stopTyping();
    }
    if (state == AppLifecycleState.resumed) _scheduleReadCheck();
    if (state != AppLifecycleState.resumed && !_vm.isMatrix) {
      accountHub.visibility.hide(widget.chatJid);
      _visibleAtLatest = null;
    }
  }

  // null means covered. A visible page can still be reading history or
  // a single thread. In that case new room messages must count as unread.
  bool? _visibleAtLatest;

  void _syncVisibility() {
    if (!_vm.isMatrix) {
      // Subscribe to changes even while this page is covered. Do not publish
      // the jump-button threshold as evidence that a new arrival was read.
      if (!_routeVisible) {
        _visibleAtLatest = null;
        accountHub.visibility.hide(widget.chatJid);
      } else {
        _scheduleReadCheck();
      }
      return;
    }
    final latest = _routeVisible ? _atBottom && !_lockThread : null;
    if (latest == _visibleAtLatest) return;
    _visibleAtLatest = latest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_active || _visibleAtLatest != latest) return;
      if (latest == null) {
        accountHub.visibility.hide(widget.chatJid);
      } else {
        accountHub.visibility.show(widget.chatJid, atLatest: latest);
        if (latest) _clearShadeForOpenChat();
      }
    });
  }

  bool get _routeVisible =>
      ModalRoute.isCurrentOf(context) != false &&
      TickerMode.valuesOf(context).enabled;

  void _scheduleReadCheck() {
    if (_readScheduled) return;
    _readScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readScheduled = false;
      unawaited(_markReadIfVisible());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _positioned() {
    _scheduleTranslations();
    if (!_vm.isMatrix) {
      _scheduleReadCheck();
    } else {
      unawaited(_markReadIfVisible());
    }
  }

  // Translation uses the same unobscured viewport on both protocols, without
  // touching either protocol’s read cursor. Coalesce layout and stream updates.
  void _scheduleTranslations() {
    if (_translationScheduled || _scrollIdle != null || !_active) return;
    final state = _translations.bar.state;
    if (state == TranslationBar.loading || state == TranslationBar.hidden) {
      return;
    }
    _translationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _translationScheduled = false;
      if (!mounted || !_active || _scrollIdle != null) return;
      _translations.pause();
      final transcript = _transcript;
      if (transcript == null ||
          !canReadTranscript(context) ||
          !identical(
            transcript.source.messages,
            ref.read(messagesProvider(widget.chatJid)).value,
          ) ||
          !ref.read(messageTranslationsProvider(widget.chatJid)).hasValue) {
        return;
      }
      final viewport = _transcriptViewport(transcript);
      if (viewport == null) return;
      final language = Localizations.localeOf(context).languageCode;
      _translations.observe(
        transcript.messagesInViewport(viewport.indices),
        language: language,
        profile: ref.read(chatLanguageProfileProvider(language)).asData?.value,
        hasTranslation: _incomingTranslations.containsKey,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  ({bool atEnd, List<int> indices})? _transcriptViewport(
    Transcript transcript,
  ) {
    if (!_didInitialScroll ||
        _draggingFile ||
        _ui.pickingFile ||
        transcript.source.thread != (_lockThread ? _currentThreadId : null)) {
      return null;
    }
    final view = View.of(context);
    return _scroll.readViewport(
      keyboardTop:
          (view.physicalSize.height - view.viewInsets.bottom) /
          view.devicePixelRatio,
      composerHeight: _mobileComposer.currentContext?.size?.height,
      headerHeight: _mobileBanners.currentContext?.size?.height,
    );
  }

  ChatMessage? _visibleBoundary() {
    if (_vm.isMatrix) {
      if (_lockThread || !_scroll.nearLatest) return null;
      if (!_atBottom) setState(() => _atBottom = true);
      return _renderedLatest;
    }
    final transcript = _transcript;
    final viewport =
        transcript != null &&
            identical(transcript.source.messages.lastOrNull, _renderedLatest)
        ? _transcriptViewport(transcript)
        : null;
    final atLatest = viewport != null && viewport.atEnd && !_lockThread;
    if (_visibleAtLatest != atLatest) {
      _visibleAtLatest = atLatest;
      accountHub.visibility.show(widget.chatJid, atLatest: atLatest);
      if (atLatest) _clearShadeForOpenChat();
    }
    return viewport == null ? null : transcript!.readThrough(viewport);
  }

  Future<void> _markReadIfVisible() async {
    if (!mounted ||
        !_active ||
        _markingRead ||
        !_didInitialScroll ||
        !canReadTranscript(context)) {
      return;
    }
    final latest = _visibleBoundary();
    if (latest == null) return;
    final previous = _lastReadMessage;
    if (previous != null) {
      if (previous.id == latest.id && previous.serverId == latest.serverId) {
        return;
      }
      if (!_vm.isMatrix &&
          (latest.timestamp.isBefore(previous.timestamp) ||
              (latest.timestamp == previous.timestamp &&
                  int.parse(latest.id) <= int.parse(previous.id)))) {
        return;
      }
    }
    _markingRead = true;
    try {
      await _vm.markRead(latest);
      _lastReadMessage = latest;
    } catch (_) {
      // Leave this row eligible on the next visibility change. Retrying
      // immediately here would spin while the connection is down.
    } finally {
      _markingRead = false;
    }
    if (!mounted || !_active) return;
    if (!_vm.isMatrix) {
      // The exact viewport can change even if the newest id did not. Coalesce
      // concurrent arrivals and scrolls; never retry a failed write in a loop.
      if (identical(_lastReadMessage, latest)) _scheduleReadCheck();
      return;
    }
    final next = _renderedLatest;
    if (next != null &&
        (next.id, next.serverId) != (latest.id, latest.serverId)) {
      unawaited(_markReadIfVisible());
    }
  }

  /// Fetches one page at the oldest edge. Scrolling away cancels positioning
  /// only. Let the timeline persist the page and keep its pagination cursor.
  /// Older rows grow the reverse list at max extent without moving the viewport.
  Future<void> _maybeLoadOlder() async {
    if (_loadingOlder || _olderExhausted || !mounted) return;
    final list = ref.read(messagesProvider(widget.chatJid)).value;
    if (list == null || list.isEmpty) return;
    final oldest = list.first;
    setState(() => _loadingOlder = true);
    HistoryPage? result;
    try {
      result = await _vm.timeline.loadOlder(
        end: oldest.timestamp,
        beforeId: _olderCursor,
      );
    } catch (_) {
      // A failed request must leave the next pull eligible to retry.
    }
    if (!mounted) return;
    // Matrix can advance its sync cursor without adding a visible row.
    // Each protocol determines completion independently of the page size.
    final first = result?.first;
    if (first != null && first.isNotEmpty) _olderCursor = first;
    setState(() => _loadingOlder = false);
    if (result?.complete == true) {
      _olderExhausted = true;
      _vm.timeline.setOlderHistoryExhausted(true).ignore();
    }
  }

  void _followToBottom({bool animate = true}) {
    _scroll.scrollToPosition(
      animate: animate && !MediaQuery.disableAnimationsOf(context),
      onDone: _positioned,
    );
  }

  /// Scheduled only when the transcript has data. If the list detaches
  /// before layout, its next build can schedule placement again.
  void _ensureInitialScroll() {
    if (_initialScrollScheduled) return;
    _initialScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initialScrollScheduled = false;
      if (!mounted || _didInitialScroll || !_scroll.hasClients) return;
      _didInitialScroll = true;
      final focus = _focusMessageAnchor;
      if (focus != null) {
        final found = _transcript?.messageForFocus(focus);
        if (found == null) {
          unawaited(_missingFocus(focus));
        } else {
          _focusAndScrollTo(found, animate: false);
        }
      } else if (_transcript?.unreadIndex != null) {
        _jumpToRow(animate: false);
      } else if (_scroll.position.extentBefore > 1) {
        _followToBottom(animate: false);
      } else {
        _markReadIfVisible();
      }
    });
  }

  /// A late disk read must never overwrite input or follow a chat switch.
  late Future<void> _draftReady;
  int _submissionRevision = 0;
  void _checkShare() {
    final pending = sharedDraft.value;
    if (pending == null || pending.key != widget.chatJid) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // A covered copy of this chat may be listening when a new one opens.
      // It must not take (or discard) the new page's hand-off.
      bool current() =>
          mounted &&
          pending.key == widget.chatJid &&
          ModalRoute.of(context)?.isCurrent == true &&
          TickerMode.valuesOf(context).enabled;
      if (!current() || !identical(sharedDraft.value, pending)) return;
      await _draftReady;
      final draft = takeComposerPrefill(pending, current: current());
      if (draft == null || !mounted) return;
      if (_vm.xmpp != null &&
          !_ui.acceptsXmppPrefill(
            requiresEmptyComposer: draft.source.requiresEmptyComposer,
            hasText: _input.text.isNotEmpty,
            replying: _replyingTo != null,
            editing: _editing != null,
            selecting: _selectionMode,
            threaded: _lockThread || _currentThreadId.isNotEmpty,
          )) {
        AppNotice.of(context).error(context.l10n.composerAlreadyInUse);
        return;
      }
      setState(() {
        _replyingTo = null;
        _editing = null;
        _selection.clear();
        _lockThread = false;
        _userSelectedThread = false;
        _currentThreadId = '';
        _currentThreadParent = '';
      });
      if (draft.text.isNotEmpty) {
        _input.selection = TextSelection.collapsed(offset: _input.text.length);
        _insertText('${_input.text.isEmpty ? '' : '\n'}${draft.text}');
      }
      if (draft.files.isNotEmpty) await _confirmFiles(draft.files);
    });
  }

  Future<void> _restoreDraft(ChatViewModel owner) async {
    final revision = _submissionRevision;
    final ({String text, RoomRecipient? recipient})? draft;
    try {
      draft = await owner.loadDraft();
    } on FormatException {
      if (mounted &&
          owner == _vm &&
          _vm.xmpp != null &&
          revision == _submissionRevision &&
          _input.text.isEmpty &&
          _ui.privateRecipient == null) {
        _vm.setPrivateRecipient((room: _peerJid, nick: '', identity: ''));
        _showNotSent(context.l10n.privateRecipientUnavailable);
      }
      return;
    }
    if (!mounted ||
        owner != _vm ||
        revision != _submissionRevision ||
        _input.text.isNotEmpty ||
        draft == null) {
      return;
    }
    if (_vm.xmpp != null) {
      if (_ui.privateRecipient != null &&
          _ui.privateRecipient != draft.recipient) {
        AppNotice.of(context).error(context.l10n.composerAlreadyInUse);
        return;
      }
      _vm.setPrivateRecipient(draft.recipient);
    }
    _input.text = draft.text;
  }

  void _showNotSent(String reason) {
    if (!mounted) return;
    AppNotice.of(context).error(context.l10n.notSent(reason));
  }

  void _onComposerFocus() {
    if (_focus.hasFocus && _stickersOpen && mounted) {
      setState(() => _stickersOpen = false);
    }
  }

  void _toggleStickers() {
    final next = !_stickersOpen;
    setState(() {
      _stickersOpen = next;
      _nextAsImage = null;
    });
    if (next) _focus.unfocus();
  }

  Future<void> _saveMessageSticker(ChatMessage message) =>
      showStickerSaveFeedback(
        context,
        () => saveChatImageToStickers(
          context,
          chatKey: widget.chatJid,
          message: message,
        ),
      );

  Future<void> _addStickerFromFile(int albumId) async {
    final picked = await _pickFiles(
      () => FilePicker.pickFile(type: FileType.image),
    );
    if (!mounted || picked == null) return;
    final bytes = await picked.readAsBytes();
    if (!mounted || bytes.isEmpty) return;
    final mime = lookupMimeType(picked.name, headerBytes: bytes) ?? 'image/png';
    if (!mime.startsWith('image/')) return;
    await _saveStickerBytes(bytes, mime, initialAlbumId: albumId);
  }

  Future<void> _saveStickerBytes(
    Uint8List bytes,
    String mime, {
    int initialAlbumId = defaultStickerAlbumId,
  }) => showStickerSaveFeedback(
    context,
    () => saveStickerToAlbums(
      context,
      _vm.stickerLibrary,
      bytes,
      mime,
      initialAlbumId: initialAlbumId,
    ),
  );

  Future<({StickerChoice choice, Uint8List? crop})?> _reviewSticker(
    Uint8List bytes, {
    required bool canCrop,
    required bool publishing,
  }) async {
    final owner = _vm;
    final l = context.l10n;
    final choice = await showAdaptiveForm<StickerChoice>(
      context: context,
      size: FormSize.confirmation,
      builder: (context) => AdaptiveDialog(
        title: Text(canCrop ? l.stickerCropQuestion : l.stickerCannotCrop),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AdaptiveImage(
              bytes,
              height: 104,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined),
            ),
            if (canCrop) Text(l.stickerCropExplanation),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              publishing ? StickerChoice.skip : StickerChoice.image,
            ),
            child: Text(publishing ? l.stickerSkip : l.sendAsImage),
          ),
          if (canCrop)
            FilledButton(
              onPressed: () => Navigator.pop(context, StickerChoice.crop),
              child: Text(l.photoCrop),
            ),
        ],
      ),
    );
    if (!mounted || choice == null || owner != _vm) return null;
    if (choice != StickerChoice.crop) return (choice: choice, crop: null);
    final crop = await showStickerCropEditor(
      context,
      bytes,
      showSaveHint: true,
    );
    if (!mounted || crop == null || owner != _vm) return null;
    return (choice: choice, crop: crop.bytes);
  }

  Future<void> _sendSticker(StickerSource source) async {
    if (_ui.sending) return;
    _followNewest = true;
    final asImage = _nextAsImage ?? ref.read<bool>(stickersAsImagesProvider);
    if (_nextAsImage != null) setState(() => _nextAsImage = null);
    final result = await _vm.sendSticker(
      review: _reviewSticker,
      source: source,
      asImage: asImage,
      threadId: _outgoingThreadId,
      threadParent: _outgoingThreadParent,
      confirm: sendConfirmation(context, chatJid: widget.chatJid),
      l10n: context.l10n,
    );
    _handleAttachmentResult(result);
  }

  void _handleAttachmentResult(SubmissionResult result) {
    if (!mounted || result is Accepted) return;
    _followNewest = false;
    if (result case Rejected(:final reason)) _showNotSent(reason);
  }

  String _stickerPackError(AppLocalizations l10n, StickerPackFailure failure) {
    return switch (failure) {
      StickerPackFailure.invalidUri => l10n.stickerPackInvalidLink,
      StickerPackFailure.notConnected => l10n.stickerPackNotConnected,
      StickerPackFailure.unsupported => l10n.stickerPackUnsupported,
      StickerPackFailure.notFound => l10n.stickerPackNotFound,
      StickerPackFailure.invalidPack => l10n.stickerPackInvalid,
      StickerPackFailure.protectedPack => l10n.stickerPackProtected,
      StickerPackFailure.emptyPack => l10n.stickerPackEmpty,
      StickerPackFailure.uploadUnavailable => l10n.stickerPackUploadUnavailable,
      StickerPackFailure.noSafeStickers => l10n.stickerPackNoStickers,
      StickerPackFailure.publishFailed => l10n.stickerPackPublishFailed,
      StickerPackFailure.network => l10n.stickerPackNetwork,
    };
  }

  Future<void> _importStickerPack({String? initialUri}) async {
    final l10n = context.l10n;
    final controller = TextEditingController(text: initialUri ?? '');
    final uri = await showAdaptiveForm<String>(
      context: context,
      builder: (context) => AdaptiveDialog(
        title: Text(l10n.stickerImportPackTitle),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 1,
          maxLines: 3,
          decoration: InputDecoration(
            hintText: l10n.stickerPackLinkHint,
            prefixIcon: const Icon(Icons.link),
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (value) {
            final text = value.trim();
            if (text.isNotEmpty) Navigator.of(context).pop(text);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () {
              final text = controller.text.trim();
              if (text.isNotEmpty) Navigator.of(context).pop(text);
            },
            child: Text(l10n.stickerPackImport),
          ),
        ],
      ),
    );
    controller.dispose();
    if (uri == null || uri.isEmpty || !mounted) return;
    final result = await _vm.importStickerPack(uri);
    if (!mounted) return;
    final notices = AppNotice.of(context);
    final failure = result.failure;
    if (failure != null || result.record == null) {
      notices.error(
        failure == null
            ? l10n.stickerPackNotFound
            : _stickerPackError(l10n, failure),
      );
      return;
    }
    notices.success(l10n.stickerPackImported);
  }

  Future<void> _publishStickerAlbum(StickerAlbum album, Set<int> ids) async {
    final l10n = context.l10n;
    final label = albumLabel(l10n, album);
    final nameController = TextEditingController(text: label);
    final summaryController = TextEditingController();
    final result = await showAdaptiveForm<({String name, String summary})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AdaptiveDialog(
          title: Text(l10n.stickerPackPublishTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.stickerPublishHint(label, ids.length)),
              const SizedBox(height: 12),
              TextField(
                controller: nameController,
                autofocus: true,
                onChanged: (_) => setDialogState(() {}),
                decoration: InputDecoration(
                  labelText: l10n.stickerPackName,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: summaryController,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: l10n.stickerPackSummary,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: nameController.text.trim().isEmpty
                  ? null
                  : () => Navigator.of(context).pop((
                      name: nameController.text.trim(),
                      summary: summaryController.text.trim(),
                    )),
              child: Text(l10n.stickerPackPublish),
            ),
          ],
        ),
      ),
    );
    nameController.dispose();
    summaryController.dispose();
    if (result == null || !mounted) return;
    final publish = await _vm.publishStickerAlbum(
      albumId: album.id,
      resourceIds: ids,
      review: _reviewSticker,
      name: result.name,
      summary: result.summary,
    );
    if (!mounted || publish == null) return;
    final notices = AppNotice.of(context);
    final failure = publish.failure;
    if (failure != null) {
      notices.error(_stickerPackError(l10n, failure));
      return;
    }
    notices.success(l10n.stickerPackPublished);
  }

  Future<void> _removeStickerPack(StickerPackRecord record) async {
    final l10n = context.l10n;
    final name = record.pack.name.trim().isEmpty
        ? l10n.stickerPackUnknownName
        : record.pack.name.trim();
    final ok = await showAdaptiveForm<bool>(
      size: FormSize.confirmation,
      context: context,
      builder: (context) => AdaptiveDialog(
        content: Text(l10n.stickerPackRemoveConfirm(name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.stickerPackRemove),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _vm.removeStickerPack(record);
    } catch (_) {
      if (!mounted) return;
      AppNotice.of(context).error(l10n.stickerPackNetwork);
    }
  }

  Future<void> _shareStickerPack(StickerPackRecord record) async {
    await Clipboard.setData(ClipboardData(text: record.uri));
    if (!mounted) return;
    AppNotice.of(context).info(context.l10n.stickerPackLinkCopied);
  }

  Future<void> _attach(
    AttachmentAction action,
    RoomRecipient? recipient,
  ) async {
    if (!mounted || !_sameRecipient(recipient)) return;
    switch (action) {
      case AttachmentAction.image:
        await _pickAndSendAttachments(type: FileType.image);
      case AttachmentAction.file:
        await _pickAndSendAttachments();
      case AttachmentAction.location:
        await _shareLocation();
      case AttachmentAction.paste:
        await _paste();
    }
  }

  Future<void> _shareLocation() async {
    final recipient = _ui.privateRecipient;
    final point = await showAdaptiveForm<GeoPoint>(
      context: context,
      builder: (_) => const LocationInputDialog(),
    );
    if (point == null || !mounted || !_sameRecipient(recipient)) return;
    await _send(location: point);
  }

  Future<bool> _canUpload() async {
    final owner = _vm;
    final recipient = _ui.privateRecipient;
    if (owner.xmpp != null && _editing != null) return false;
    if (_ui.needsRoomJoin || _ui.sending || _ui.pickingFile) return false;
    final available = await owner.isUploadAvailable();
    if (!mounted || owner != _vm || _ui.sending || _ui.pickingFile) {
      return false;
    }
    if (!available) {
      AppNotice.of(context).error(context.l10n.httpUploadUnavailable);
    }
    return available && _sameRecipient(recipient);
  }

  bool _sameRecipient(RoomRecipient? expected) {
    if (_vm.xmpp != null && _editing != null) return false;
    if (_ui.privateRecipient == expected) return true;
    _showNotSent(context.l10n.privateRecipientUnavailable);
    return false;
  }

  Future<T?> _pickFiles<T>(Future<T?> Function() pick) async {
    if (_ui.pickingFile) return null;
    final owner = _vm;
    owner.setPickingFile(true);
    try {
      // Paint the barrier before the native picker steals the next frame.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || owner != _vm) return null;
      final result = await pick();
      return mounted && owner == _vm ? result : null;
    } on PlatformException catch (error) {
      if (mounted) {
        AppNotice.of(context)
            .error(context.l10n.uploadFailed(error.toString()));
      }
      return null;
    } finally {
      owner.setPickingFile(false);
    }
  }

  Future<void> _pickAndSendAttachments({FileType type = FileType.any}) async {
    final recipient = _ui.privateRecipient;
    if (!await _canUpload() || !mounted) return;
    final picked = await _pickFiles(() => FilePicker.pickFiles(type: type));
    if (!mounted ||
        picked == null ||
        picked.isEmpty ||
        !_sameRecipient(recipient)) {
      return;
    }
    await _reviewAttachments([
      for (final file in picked) (name: file.name, read: file.readAsBytes),
    ], confirmFiles: false);
  }

  void _insertText(String text) {
    _input.insert(text);
    _vm.onInputChanged(_input.text);
  }

  Future<void> _paste({bool textFallback = false}) async {
    final owner = _vm;
    final recipient = _ui.privateRecipient;
    final List<XFile> files;
    try {
      files = await clipboardFiles();
    } on PlatformException {
      if (mounted) AppNotice.of(context).error(context.l10n.shareFailed);
      return;
    }
    if (!mounted || owner != _vm || !_sameRecipient(recipient)) return;
    if (files.isNotEmpty) return _confirmFiles(files);
    if (textFallback) {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (mounted &&
          owner == _vm &&
          data?.text != null &&
          _sameRecipient(recipient)) {
        _insertText(data!.text!);
      }
    } else {
      AppNotice.of(context).info(context.l10n.clipboardEmpty);
    }
  }

  /// Uploads [bytes] and sends them as a file message.
  ///
  /// Shared by the attach button, voice clips, and a desktop file drop.
  Future<SubmissionResult> _uploadAndSend(
    List<int> bytes, {
    required String fileName,
    String? mimeOverride,
  }) async {
    _followNewest = true;
    final result = await _vm.sendAttachmentBytes(
      bytes,
      threadId: _outgoingThreadId,
      threadParent: _outgoingThreadParent,
      fileName: fileName,
      confirm: sendConfirmation(context, chatJid: widget.chatJid),
      l10n: context.l10n,
      mimeOverride: mimeOverride,
    );
    _handleAttachmentResult(result);
    return result;
  }

  /// Files dragged onto the chat. Confirmed before anything is uploaded,
  /// the same way FluffyChat opens a send dialog on drop.
  Future<void> _onFilesDropped(DropDoneDetails details) async {
    setState(() => _draggingFile = false);
    await _confirmFiles(details.files);
  }

  Future<void> _confirmFiles(List<XFile> files) async {
    if (files.isEmpty || !await _canUpload() || !mounted) return;
    await _reviewAttachments([
      for (final file in files)
        (
          name: file.name.trim().isEmpty ? 'file' : file.name,
          read: file.readAsBytes,
        ),
    ], confirmFiles: true);
  }

  Future<void> _reviewAttachments(
    List<PendingAttachment> files, {
    required bool confirmFiles,
  }) async {
    final owner = _vm;
    final recipient = _ui.privateRecipient;
    Future<Uint8List?> read(PendingAttachment file) async {
      try {
        return await file.read();
      } catch (e) {
        if (mounted) {
          AppNotice.of(context).error(context.l10n.uploadFailed(e.toString()));
        }
        return null;
      }
    }

    PreparedPhoto? single;
    if (files.length == 1 &&
        (!confirmFiles ||
            photoPreview(files.first.name) != null ||
            lookupMimeType(files.first.name) == null)) {
      final bytes = await read(files.first);
      if (!mounted || owner != _vm || bytes == null || bytes.isEmpty) return;
      final name = files.first.name;
      files = [(name: name, read: () async => bytes)];
      if (photoPreview(name, bytes) != null) {
        single = (name: name, bytes: bytes);
      }
    }
    if (confirmFiles ||
        single != null ||
        (files.length > 1 &&
            files.any((file) => photoPreview(file.name) != null))) {
      final confirmed = await showAdaptiveForm<List<PendingAttachment>>(
        size: FormSize.large,
        context: context,
        builder: (_) => AttachmentPreview(files, single: single),
      );
      if (confirmed == null) return;
      files = confirmed;
    }
    for (final file in files) {
      if (!mounted || owner != _vm || _ui.sending) return;
      final bytes = await read(file);
      if (!mounted || owner != _vm) return;
      if (bytes == null || bytes.isEmpty) continue;
      final cleaned = await prepareMediaForSend(context, bytes);
      if (!mounted || owner != _vm || !_sameRecipient(recipient)) return;
      if (cleaned == null) continue;
      // Do not reopen key discovery for the next file after cancellation.
      final result = await _uploadAndSend(cleaned, fileName: file.name);
      if (result is Cancelled) return;
    }
  }

  /// Upload a hold-to-talk clip (Telegram MediaController → sendMessage).
  Future<void> _sendVoice(VoiceClip clip) async {
    final recipient = _ui.privateRecipient;
    if (!await _canUpload() || !mounted) return;
    await ref.read(voicePlaybackControllerProvider).close();
    if (!mounted || !await previewVoice(context, widget.chatJid, clip)) return;
    if (!mounted || !_sameRecipient(recipient)) return;
    await _uploadAndSend(
      clip.bytes,
      fileName: clip.fileName,
      mimeOverride: clip.mime,
    );
  }

  /// Conversations `highlightInConference`: tap an occupant avatar to address them.
  void _mentionOccupant(String nick) {
    if (nick.trim().isEmpty || _selectionMode || _editing != null) return;
    final sel = _input.selection;
    // Avatar taps unfocus the field and invalidate selection — fall back to end.
    final start = sel.isValid ? sel.extentOffset : _input.text.length;
    final edit = _mentions.apply(
      text: _input.text,
      selectionStart: start,
      nick: nick,
      occupantNicks: [...?_ui.room?.memberNames],
    );
    _input.value = TextEditingValue(
      text: edit.text,
      selection: TextSelection.collapsed(offset: edit.selection),
    );
    _vm.onInputChanged(edit.text);
    _focus.requestFocus();
  }

  /// Shared by group avatar long-press and the desktop member list.
  ///
  /// Uses the *live* roster entry (Gajim). A historical message does not keep
  /// kick/voice available after the sender goes offline; affiliation actions
  /// still need a real JID on that live entry (or an offline affiliate stub).
  Future<void> _openMemberActions(BuildContext anchor, String nick) async {
    if (nick.trim().isEmpty) return;
    final room = _ui.room;
    if (room == null) return;
    final nav = await room.memberActions(anchor, ref, nick);
    if (!mounted || nav == null) return;
    final jid = nav.directChatId;
    if (jid != null && jid.isNotEmpty) {
      final accountId = _chatRef.accountId;
      openChat(context, ChatRef(accountId: accountId, conversationId: jid).key);
      return;
    }
    if (nav.privateRecipient case final recipient?) {
      _addressPrivately(recipient);
    }
  }

  void _addressPrivately(RoomRecipient recipient) {
    if (!recipient.verified || recipient.room != _peerJid) {
      _showNotSent(context.l10n.privateRecipientUnavailable);
      return;
    }
    if (_ui.sending ||
        _ui.pickingFile ||
        _editing != null ||
        (_ui.privateRecipient != recipient &&
            (_input.text.isNotEmpty || _replyingTo != null))) {
      AppNotice.of(context).error(context.l10n.composerAlreadyInUse);
      return;
    }
    _vm.setPrivateRecipient(recipient);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  bool get _threadsEnabled =>
      _vm.isMatrix || (_vm.xmpp != null && ref.read(showThreadFeatureProvider));

  String get _outgoingThreadId => _threadsEnabled ? _currentThreadId : '';
  String get _outgoingThreadParent =>
      _outgoingThreadId.isEmpty ? '' : _currentThreadParent;

  /// Quote sources are independent of thread membership.
  List<ChatMessage> _visibleMessages(List<ChatMessage> list) {
    if (!_lockThread || _currentThreadId.isEmpty) return list;
    final matrix = _vm.matrixTimeline;
    if (matrix != null) return matrix.threadMessages(_currentThreadId, list);
    return _vm.xmpp?.threadMessages(_currentThreadId, list) ?? list;
  }

  void _setAutomaticThread(String id, {String parent = ''}) {
    if (_currentThreadId == id && _currentThreadParent == parent) return;
    setState(() {
      _currentThreadId = id;
      _currentThreadParent = parent;
    });
  }

  void _newThread() {
    if (_vm.isMatrix || !_threadsEnabled) return;
    final id = _vm.xmpp!.newThread();
    setState(() {
      _lockThread = false;
      _currentThreadId = id;
      _currentThreadParent = '';
      _userSelectedThread = true;
    });
  }

  void _clearThread() {
    setState(() {
      if (_vm.isMatrix) _replyingTo = null;
      _lockThread = false;
      _currentThreadId = '';
      _currentThreadParent = '';
      _userSelectedThread = true;
    });
  }

  void _lockToThread(String threadId, {String parent = ''}) {
    if (threadId.isEmpty) return;
    unawaited(_vm.matrixTimeline?.loadThread(threadId));
    setState(() {
      if (_vm.isMatrix) _replyingTo = null;
      _currentThreadId = threadId;
      _currentThreadParent = parent;
      _userSelectedThread = true;
      _lockThread = true;
    });
  }

  void _unlockThread() {
    if (!_lockThread) return;
    if (_vm.isMatrix) return _clearThread();
    setState(() {
      _lockThread = false;
      _userSelectedThread = false;
    });
    _updateThreadFromLastMessage();
  }

  /// Monocles `updateThreadFromLastMessage`.
  void _updateThreadFromLastMessage() {
    if (_vm.isMatrix) return;
    if (!_threadsEnabled ||
        _userSelectedThread ||
        _input.text.trim().isNotEmpty) {
      return;
    }
    final list = ref.read(messagesProvider(widget.chatJid)).value;
    // Empty chat: stay unthreaded so "send normally" works without visiting
    // Settings. Monocles pre-creates a UUID here; we wait for an explicit +.
    if (list == null || list.isEmpty) {
      _setAutomaticThread('');
      return;
    }
    final last = list.last;
    if (_ui.isGroup) {
      if (last.privateRecipient != _ui.privateRecipient) return;
      final follow = ref.read(followThreadInChannelProvider);
      // Incoming rows: only auto-follow when the pref is on.
      if (last.incoming && !follow) return;
    }
    _setAutomaticThread(last.threadId, parent: last.threadParent);
  }

  /// Adopt [message]'s thread when replying (monocles `quoteMessage`).
  void _adoptThreadForReply(ChatMessage message) {
    if (!_threadsEnabled) return;
    if (_vm.isMatrix) {
      // A normal reply to the root outside a thread stays in the main timeline.
      if (message.threadId.isNotEmpty && message.threadId != message.eventId) {
        _lockToThread(message.threadId);
      }
      return;
    }
    var id = message.threadId;
    var parent = message.threadParent;
    // MUC + no thread on the target: try a sibling reply's thread, else fork.
    if (id.isEmpty && _ui.isGroup) {
      final list = ref.read(messagesProvider(widget.chatJid)).value ?? const [];
      id = _vm.xmpp!.threadForGroupReply(message, list);
      parent = '';
    }
    setState(() {
      _currentThreadId = id;
      _currentThreadParent = parent;
      _userSelectedThread = true;
    });
  }

  Future<void> _schedule() async {
    final raw = _input.text;
    final chat = _chatRef;
    if (_ui.sending || raw.trim().isEmpty || _ui.privateRecipient != null) {
      return;
    }
    final session = accountHub.session(chat.accountId);
    if (session == null) return;
    final saved = await editScheduledMessage(
      context,
      session,
      chat.conversationId,
      initial: raw,
    );
    if (!saved || !mounted || chat.key != widget.chatJid) return;
    if (_input.text == raw) {
      _input.clear();
      _vm.onInputChanged('');
    }
    AppNotice.of(context).success(context.l10n.messageScheduled);
  }

  Future<void> _joinRoom() async {
    final vm = _vm;
    final failure = await vm.xmpp!.joinRoom();
    if (mounted && vm == _vm && failure != null) {
      AppNotice.of(context).error(describeRoomJoinError(context.l10n, failure));
    }
  }

  bool _preparingBody = false;
  Future<void> _send({GeoPoint? location}) async {
    if (_ui.sending || _ui.needsRoomJoin || _preparingBody) return;
    final recipient = _ui.privateRecipient;
    final submission = _input.snapshotMessage(location: location);
    if (submission == null) return;
    final owner = _vm;
    final reply = _replyingTo;
    final threadId = _outgoingThreadId;
    final threadParent = _outgoingThreadParent;
    setState(() => _preparingBody = true);
    final String? body;
    try {
      body = await prepareBodyForSend(context, submission.body);
    } finally {
      if (mounted) setState(() => _preparingBody = false);
    }
    if (!mounted ||
        owner != _vm ||
        body == null ||
        !_sameRecipient(recipient)) {
      return;
    }
    // After insertion the bubble owns delivery feedback.
    // Watch for the row instead of scrolling now: `sendText` resolves the track
    // first, so the bubble does not exist yet at the next frame.
    _followNewest = true;
    final result = await _vm.sendText(
      body,
      draft: submission.draft,
      onRetained: () {
        if (!mounted || owner != _vm) return;
        if (_ui.privateRecipient == recipient &&
            submission.draft != null &&
            _input.text == submission.draft) {
          _submissionRevision++;
          _input.clear();
        }
        if (reply != null && _replyingTo == reply) {
          setState(() => _replyingTo = null);
        }
      },
      confirm: sendConfirmation(context, chatJid: widget.chatJid),
      l10n: context.l10n,
      reply: reply,
      threadId: threadId,
      threadParent: threadParent,
    );
    if (!mounted || owner != _vm) return;
    if (result is! Accepted) _followNewest = false;
    if (result case Rejected(:final reason)) _showNotSent(reason);
  }

  /// Loads the saved front row. Ignored if the user already picked an emoji
  /// while the read was in flight: that newer choice must not be overwritten
  /// by the one from disk.
  Future<void> _restoreQuickReactions() async {
    final loaded = await loadQuickReactions();
    if (!mounted || !identical(_quickReactions, kQuickReactions)) return;
    _quickReactions = loaded;
  }

  /// Adds or withdraws [emoji] on the message addressed by [targetId].
  Future<void> _toggleReaction(String targetId, String emoji) async {
    final ok = await _vm.toggleReaction(targetId, emoji);
    if (ok || !mounted) return;
    AppNotice.of(context).error(context.l10n.reactionSendFailed);
  }

  Future<void> _showPinned() async {
    if (!mounted) return;
    final isGroup = _ui.isGroup;
    final isMatrix = _vm.isMatrix;
    final id = await showAdaptiveForm<String>(
      context: context,
      size: FormSize.large,
      builder: (_) => PinnedSheet(
        chatJid: widget.chatJid,
        onUnpin: _vm.unpin,
        isMatrix: isMatrix,
        isGroup: isGroup,
      ),
    );
    if (mounted && id != null) _jumpToReply(id);
  }

  String _replyBodyFor(ChatMessage message) {
    final body = message.body.trim();
    return body.isNotEmpty ? message.body : message.forwardBody;
  }

  String _replyAuthorFor(ChatMessage message) {
    if (!message.incoming) return context.l10n.you;
    if (_ui.isGroup) {
      final member = _ui.room?.memberIdentity(message.sender);
      return member?.name ?? occupantNick(message.sender) ?? message.sender;
    }
    return _peerJid;
  }

  void _applyReply(ChatMessage message, String body) {
    if (_vm.xmpp != null && (_ui.isGroup || message.privateRecipient != null)) {
      final recipient = message.privateRecipient;
      if (!message.publicRoomMessage &&
          (recipient == null || !recipient.verified)) {
        _showNotSent(context.l10n.privateRecipientUnavailable);
        return;
      }
      if (recipient != null && !message.security.plaintext) {
        _showNotSent(context.l10n.privateMessageEncryptionUnavailable);
        return;
      }
      if (_ui.privateRecipient != null &&
          _ui.privateRecipient != recipient &&
          _input.text.isNotEmpty) {
        AppNotice.of(context).error(context.l10n.composerAlreadyInUse);
        return;
      }
      _vm.setPrivateRecipient(recipient);
      if (_input.text.isNotEmpty) _vm.onInputChanged(_input.text);
    }
    _adoptThreadForReply(message);
    setState(() {
      _replyingTo = (
        id: message.eventId,
        body: body,
        author: _replyAuthorFor(message),
      );
      _editing = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _startReply(ChatMessage message, String body) {
    final trimmed = body.trim();
    _applyReply(message, trimmed.isNotEmpty ? trimmed : _replyBodyFor(message));
  }

  void _replyToMessage(ChatMessage message) {
    _applyReply(message, _replyBodyFor(message));
    _focusAndScrollTo(message);
  }

  void _clearReply() {
    if (_replyingTo == null) return;
    setState(() => _replyingTo = null);
  }

  /// Telegram Desktop: Up in an empty composer edits the last own message.
  void _editLastMessage() {
    if (_selectionMode || _editing != null || _replyingTo != null) return;
    final list =
        ref.read(messagesProvider(widget.chatJid)).value ??
        const <ChatMessage>[];
    ChatMessage? target;
    for (final m in _visibleMessages(list).reversed) {
      if (m.incoming || m.retracted || m.security.decryptionFailed) continue;
      final isFile = m.mediaUrl.isNotEmpty || m.localPath.isNotEmpty;
      final addressable = _vm.isMatrix
          ? m.eventId.startsWith(r'$')
          : m.eventId.isNotEmpty;
      if (!m.isPoll && !isFile && addressable && m.body.trim().isNotEmpty) {
        target = m;
        break;
      }
    }
    if (target == null) return;
    _startEdit(target, target.body);
  }

  void _startEdit(ChatMessage message, String body) {
    setState(() {
      _editing = (
        id: message.eventId,
        body: body,
        recipient: message.privateRecipient,
      );
      _replyingTo = null;
    });
  }

  /// Telegram Desktop Ctrl+Up / Ctrl+Down: cycle the reply target through
  /// the visible transcript (-1 older, +1 newer; past the newest clears).
  void _cycleReply(int direction) {
    if (_selectionMode || _editing != null) return;
    final list = _visibleMessages(
      ref.read(messagesProvider(widget.chatJid)).value ?? const <ChatMessage>[],
    );
    if (list.isEmpty) return;
    bool selectable(ChatMessage m) =>
        !m.retracted &&
        !m.security.decryptionFailed &&
        (_vm.isMatrix ? m.eventId.startsWith(r'$') : m.eventId.isNotEmpty);
    ChatMessage? firstFromEnd() {
      for (final m in list.reversed) {
        if (selectable(m)) return m;
      }
      return null;
    }

    final current = _replyingTo?.id;
    if (current == null || current.isEmpty) {
      if (direction > 0) return;
      final target = firstFromEnd();
      if (target != null) _replyToMessage(target);
      return;
    }
    final index = list.indexWhere((m) => m.eventId == current);
    if (index < 0) {
      if (direction > 0) {
        _clearReply();
      } else {
        final target = firstFromEnd();
        if (target != null) _replyToMessage(target);
      }
      return;
    }
    if (direction > 0) {
      if (index >= list.length - 1) {
        _clearReply();
        return;
      }
      for (var i = index + 1; i < list.length; i++) {
        if (selectable(list[i])) {
          _replyToMessage(list[i]);
          return;
        }
      }
      _clearReply();
      return;
    }
    for (var i = index - 1; i >= 0; i--) {
      if (selectable(list[i])) {
        _replyToMessage(list[i]);
        return;
      }
    }
  }

  /// Escape exits selection, reply, edit or the sticker panel, in that order.
  void _onComposerEscape() {
    if (!mounted) return;
    if (_selectionMode) {
      _clearSelection();
    } else if (_editing != null) {
      setState(() => _editing = null);
    } else if (_replyingTo != null) {
      _clearReply();
    } else if (_stickersOpen) {
      setState(() => _stickersOpen = false);
    }
  }

  Future<void> _openChatProfile() => openConversationProfile(
    context,
    chatJid: widget.chatJid,
    embedded: AppLayout.isDesktop,
    focus: _focus,
    group: _ui.isGroup,
  );

  /// Tap/long-press message menu: the context menu, then whatever it leads to.
  Future<void> _showMessageMenu(
    ChatMessage message,
    String body,
    Rect anchor, {
    Offset? pointer,
  }) async {
    if (!mounted) return;
    final request = ++_menuRequest;
    dismissActiveMessageMenu();
    if (!message.incoming &&
        message.sendStatus == MessageSendStatus.sendFailed) {
      final l = context.l10n;
      final action = await failedMessageActions(context, message, anchor);
      if (!mounted || action == null) return;
      if (action == 'delete') {
        await _vm.discardFailed(message);
        return;
      }
      if (action == 'details') {
        await showMessageDetails(context, widget.chatJid, message);
        return;
      }
      String? edited;
      if (action == 'edit') {
        final text = await editFailedText(context, message.body);
        if (text == null || !mounted) return;
        edited = await prepareBodyForSend(context, text);
        if (edited == null || !mounted) return;
      }
      try {
        final ok = await _vm.retry(
          message,
          sendConfirmation(context, chatJid: widget.chatJid),
          l,
          edited: edited,
        );
        if (!ok && mounted) _showNotSent(l.messageNotDeliveredTitle);
      } on SubmissionFailure catch (failure) {
        if (mounted) _showNotSent(failure.label(l));
      } catch (_) {
        if (mounted) _showNotSent(l.notConnectedTryAgain);
      }
      return;
    }
    final pinned = await _vm.isPinned(message.eventId);
    final pinTargetUnique = _vm.isMatrix
        ? true
        : await _vm.isPinTargetUnique(message);
    if (!mounted || request != _menuRequest) return;

    final isFileMessage =
        message.mediaUrl.isNotEmpty || message.localPath.isNotEmpty;
    final decrypted = !message.security.decryptionFailed && !message.retracted;
    final offerTranslate = canOfferTranslate(
      body: body,
      decrypted: decrypted,
      retracted: message.retracted,
      hasMedia: isFileMessage,
    );
    final stickerPackUri =
        StickerMessageMeta.parse(message.mediaName)?.packUri.trim() ?? '';
    final actions = MessageActions.for_(
      mine: !message.incoming,
      moderate:
          _ui.canModerate && message.incoming && message.serverId.isNotEmpty,
      groupchat: _ui.isGroup,
      privateMessage: message.privateRecipient != null,
      hasRoomStanzaId: message.serverId.isNotEmpty,
      retracted: message.retracted,
      // An undecryptable message has no body to copy or correct; offering
      // either would act on a placeholder.
      decrypted: decrypted,
      matrix: _vm.isMatrix,
      plaintext: _vm.xmpp != null && message.security.plaintext,
      addressable: _vm.isMatrix
          ? message.eventId.startsWith(r'$')
          : message.eventId.isNotEmpty,
      editable:
          !message.isPoll &&
          !isFileMessage &&
          (!_vm.isMatrix || message.eventId.startsWith(r'$')),
      pinTargetUnique: pinTargetUnique,
      pinned: pinned,
      canSaveFile: isFileMessage && mediaStore.existsSync(message.localPath),
      canSaveSticker: canSaveChatImageToStickers(message),
      canAddStickerPack:
          !_vm.isMatrix && !message.retracted && stickerPackUri.isNotEmpty,
      canTranslate: offerTranslate,
      canOnlyThisThread:
          _threadsEnabled &&
          !message.retracted &&
          (_vm.isMatrix
              ? message.eventId.startsWith(r'$')
              : message.threadId.isNotEmpty),
      startsThread: _vm.isMatrix && message.threadId.isEmpty,
    );
    if (actions.isEmpty) return;

    final picked = await showMessageMenu(
      context,
      actions: actions,
      anchor: anchor,
      quickReactions: _quickReactions,
      pointer: pointer,
      edited: message.editedAt != null,
    );
    if (!mounted || picked == null) return;

    if (picked is MessageMenuReaction) {
      // An emoji from the full palette joins the front row, so reopening the
      // menu shows it without opening the palette again. Picks from the front
      // row are already there and keep their order.
      if (picked.fromMore) {
        _quickReactions = promoteQuickReaction(_quickReactions, picked.emoji);
        unawaited(saveQuickReactions(_quickReactions));
      }
      unawaited(_toggleReaction(message.eventId, picked.emoji));
      return;
    }
    final choice = (picked as MessageMenuAction).action;

    switch (choice) {
      case MessageAction.copyLink:
        await _copyToClipboard(
          matrixEventLink(message.conversationId, message.eventId),
        );
      case MessageAction.details:
        await showMessageDetails(context, widget.chatJid, message);
      case MessageAction.reply:
        _startReply(message, body);
      case MessageAction.onlyThisThread:
        if (message.privateRecipient case final recipient?) {
          _addressPrivately(recipient);
          if (_ui.privateRecipient != recipient) return;
        }
        _lockToThread(
          message.threadId.isEmpty ? message.eventId : message.threadId,
          parent: message.threadParent,
        );
      case MessageAction.copy:
        unawaited(_copyToClipboard(body));
      case MessageAction.translate:
        _translateMessage(message, body);
      case MessageAction.select:
        _toggleSelected(message);
      case MessageAction.selectUpTo:
        _selectUpTo(message);
      case MessageAction.copySelected:
      case MessageAction.forwardSelected:
      case MessageAction.retractSelected:
      case MessageAction.pinSelected:
      case MessageAction.unpinSelected:
      case MessageAction.clearSelection:
        break;
      case MessageAction.report:
        await reportMatrixEvent(context, _vm.matrix!, message);
      case MessageAction.forward:
        if (_vm.matrix case final actions?) {
          await forwardMatrixMessages(context, actions, [message]);
        } else {
          await _forwardMessage(message, body);
        }
      case MessageAction.saveFile:
        await saveMessageFile(context, message);
      case MessageAction.saveSticker:
        await _saveMessageSticker(message);
      case MessageAction.addStickerPack:
        if (stickerPackUri.isNotEmpty) {
          await _importStickerPack(initialUri: stickerPackUri);
        }
      case MessageAction.pin:
        if (_vm.isMatrix) {
          await _vm.togglePinned(message.eventId);
        } else {
          await _vm.setPinnedMessage(message, !pinned);
        }
        if (mounted) setState(() {});
      case MessageAction.edit:
        _startEdit(message, body);
      case MessageAction.retract:
        if (!await _confirmRetract()) return;
        await _doRetract(message);
    }
  }

  void _translateMessage(ChatMessage message, String body) {
    if (_translations.configured == null) {
      AppNotice.of(context).error(context.l10n.translationNotConfigured);
      return;
    }
    _translations.translate(
      message,
      body,
      Localizations.localeOf(context).languageCode,
    );
  }

  Future<void> _copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    AppNotice.of(context).info(context.l10n.copied);
  }

  /// Retracts [message]; the view model applies it locally only after the
  /// send succeeded.
  Future<void> _doRetract(ChatMessage message) async {
    final sent = await _vm.retractMessage(message.eventId);
    if (!mounted) return;
    if (!sent) {
      AppNotice.of(context).error(context.l10n.cannotRetractUnsentMessage);
      return;
    }
    setState(() {});
  }

  /// Long-press forward: XEP-0297 plaintext `<forwarded/>`.
  Future<void> _forwardMessage(ChatMessage message, String body) async {
    if (!mounted) return;
    final wire = body.trim().isNotEmpty ? body : message.forwardBody;
    if (wire.trim().isEmpty) return;
    if (!message.security.plaintext) {
      AppNotice.of(context).error(context.l10n.cannotForwardEncrypted);
      return;
    }
    final items = [(message: message, body: wire)];
    await _pickTargetAndForwardStanza(items, selectionCount: 1);
  }

  /// Sends a correction for [_editing] and stores it.
  Future<void> _submitCorrection(String body) async {
    final targetId = _editing?.id;
    if (targetId == null) return;
    final failure = await _vm.submitCorrection(
      targetId,
      body,
      confirm: sendConfirmation(context, chatJid: widget.chatJid),
      l10n: context.l10n,
    );
    if (!mounted || _editing?.id != targetId) return;
    if (failure != null) {
      AppNotice.of(context).error(context.l10n.notCorrected(failure));
      return;
    }
    setState(() => _editing = null);
  }

  /// Telegram caps multi-select at 100 (`ChatActivity` selection).
  static const _maxSelection = 100;

  /// Mobile long-press enters multi-select instead of opening the menu.
  void _longPressMessage(ChatMessage message) {
    if (!isSelectableMessage(message)) return;
    if (!_selectionMode) unawaited(HapticFeedback.mediumImpact());
    _toggleSelected(message);
  }

  /// Adds or removes [message] from the selection.
  ///
  /// A message with no addressable id cannot be forwarded or retracted, so it
  /// is not selectable at all — offering it would produce a selection the user
  /// cannot act on.
  void _toggleSelected(ChatMessage message) {
    if (!isSelectableMessage(message)) return;
    final removing = _selection.contains(message.eventId);
    if (!removing && _selection.length >= _maxSelection) {
      AppNotice.of(context)
          .warning(context.l10n.selectionLimitReached(_maxSelection));
      return;
    }
    setState(() {
      // Entering selection dismisses the reply / edit chrome.
      if (_selection.isEmpty) {
        _replyingTo = null;
        _editing = null;
      }
      if (removing) {
        _selection.remove(message.eventId);
      } else {
        _selection.add(message.eventId);
      }
    });
  }

  void _clearSelection() => setState(_selection.clear);

  bool _isSelectableMessage(ChatMessage message) =>
      isSelectableMessage(message);

  /// Telegram Desktop "Select up to this message": from the nearest selected
  /// row to [target], select every selectable message between them. Returns
  /// empty when the action is unavailable (missing row, limit exceeded).
  List<ChatMessage> _selectionUpTo(ChatMessage target) {
    final list = _visibleMessages(
      ref.read(messagesProvider(widget.chatJid)).value ?? const <ChatMessage>[],
    );
    return selectRangeUpTo(
      list,
      selected: _selection.toSet(),
      targetId: target.eventId,
      limit: _maxSelection,
    );
  }

  void _selectUpTo(ChatMessage target) {
    final extra = _selectionUpTo(target);
    if (extra.isEmpty) return;
    setState(() {
      if (_selection.isEmpty) {
        _replyingTo = null;
        _editing = null;
      }
      for (final message in extra) {
        if (!_selection.contains(message.eventId)) {
          _selection.add(message.eventId);
        }
      }
    });
  }

  /// Right-click in selection mode matches Telegram Desktop: a selected row
  /// opens the bulk selection menu, while an unselected row offers Select and
  /// Select up to this message. Outside selection mode it is the normal menu.
  Future<void> _showMessageSecondaryMenu(
    ChatMessage message,
    String body,
    Rect anchor,
    Offset globalPosition,
  ) async {
    if (!mounted) return;
    if (!_selectionMode) {
      await _showMessageMenu(message, body, anchor, pointer: globalPosition);
      return;
    }
    if (message.eventId.isNotEmpty && _selection.contains(message.eventId)) {
      await _showSelectionMenu(anchor, target: message);
      return;
    }
    if (!_isSelectableMessage(message)) return;
    final canSelectUpTo = _selectionUpTo(message).isNotEmpty;
    final picked = await showMessageMenu(
      context,
      actions: MessageActions.forSelectionTarget(canSelectUpTo: canSelectUpTo),
      anchor: anchor,
    );
    if (!mounted || picked is! MessageMenuAction) return;
    switch (picked.action) {
      case MessageAction.select:
        _toggleSelected(message);
      case MessageAction.selectUpTo:
        _selectUpTo(message);
      default:
        break;
    }
  }

  /// Telegram Desktop over-selection context menu: bulk actions on the whole
  /// picked set plus Clear selection. [target] is the selected row that was
  /// right-clicked, so Reply still addresses that specific message.
  Future<void> _showSelectionMenu(Rect anchor, {ChatMessage? target}) async {
    if (!mounted || _selection.isEmpty) return;
    final ids = List<String>.from(_selection);
    final selected = _selectedMessages(ids);
    final matrix = _vm.matrix;
    final canCopy = _transcriptItemsForIds(ids).isNotEmpty;
    final canForward =
        selected.length == ids.length &&
        selected.isNotEmpty &&
        selected.every(
          (m) =>
              !m.retracted &&
              !m.security.decryptionFailed &&
              (m.body.trim().isNotEmpty ||
                  (matrix != null && m.mediaUrl.isNotEmpty)),
        );
    final canRetract = selected.any(
      (m) => !m.incoming && !m.retracted && m.eventId.isNotEmpty,
    );
    final values = ref.read(pinnedIdsProvider(widget.chatJid)).value;
    final pinned =
        values ??
        [
          if (!_vm.isMatrix)
            for (final id in ids)
              if (await _vm.isPinned(id)) id,
        ];
    final bool canPin;
    final bool canUnpin;
    final pinTargets = _vm.isMatrix
        ? ids
        : await pinnableSelectionIds(
            _selectedMessages(ids),
            isUniqueTarget: _vm.isPinTargetUnique,
          );
    final pinActions = selectionPinAvailability(
      selectedIds: ids,
      pinnableIds: pinTargets,
      pinnedIds: pinned.toSet(),
    );
    canPin = pinActions.canPin;
    canUnpin = pinActions.canUnpin;
    final canReply =
        target != null &&
        !target.retracted &&
        !target.security.decryptionFailed &&
        target.eventId.isNotEmpty;
    if (!mounted) return;
    final picked = await showMessageMenu(
      context,
      actions: MessageActions.forSelection(
        canReply: canReply,
        canCopy: canCopy,
        canForward: canForward,
        canRetract: canRetract,
        canPin: canPin,
        canUnpin: canUnpin,
      ),
      anchor: anchor,
    );
    if (!mounted || picked is! MessageMenuAction) return;
    switch (picked.action) {
      case MessageAction.reply:
        if (target != null) _startReply(target, _replyBodyFor(target));
      case MessageAction.copySelected:
        await _copySelectedMessages();
      case MessageAction.forwardSelected:
        await _forwardSelection(context, globalAnchor: anchor);
      case MessageAction.pinSelected:
        await _setSelectionPinned(true, expected: selected);
      case MessageAction.unpinSelected:
        await _setSelectionPinned(false, expected: selected);
      case MessageAction.retractSelected:
        await _deleteSelection();
      case MessageAction.clearSelection:
        _clearSelection();
      default:
        break;
    }
  }

  Future<void> _setSelectionPinned(
    bool pinned, {
    required List<ChatMessage> expected,
  }) async {
    final ids = List<String>.from(_selection);
    if (ids.isEmpty) return;
    if (_vm.isMatrix) {
      final pinnedIds =
          ref.read(pinnedIdsProvider(widget.chatJid)).value ?? const <String>[];
      for (final id in ids) {
        if (pinned && !pinnedIds.contains(id)) {
          await _vm.togglePinned(id);
        } else if (!pinned && pinnedIds.contains(id)) {
          await _vm.unpin(id);
        }
      }
    } else {
      // Revalidate the exact selected rows in the write transaction: the list
      // can change while the menu is open.
      for (final message in expected) {
        if (message.retracted || message.eventId.isEmpty) continue;
        await _vm.setPinnedMessage(message, pinned);
      }
    }
    if (!mounted) return;
    setState(() {});
    _clearSelection();
  }

  /// Copy selected messages as a quoted transcript.
  Future<void> _copySelectedMessages() async {
    if (_selection.isEmpty) return;
    final text = formatQuotedTranscript(
      _transcriptItemsForIds(_selection.toList()),
    );
    if (text.isEmpty) {
      AppNotice.of(context).info(context.l10n.nothingToCopy);
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    AppNotice.of(context).info(context.l10n.copied);
    _clearSelection();
  }

  Future<void> _forwardSelection(
    BuildContext anchor, {
    Rect? globalAnchor,
  }) async {
    if (!mounted || _selection.isEmpty) return;
    final matrix = _vm.matrix;
    final selected = _selectedMessages(_selection.toList());
    final messages = selected
        .where(
          (m) =>
              !m.retracted &&
              !m.security.decryptionFailed &&
              (m.body.trim().isNotEmpty ||
                  matrix != null && m.mediaUrl.isNotEmpty),
        )
        .toList();
    if (messages.isEmpty ||
        matrix != null && messages.length != _selection.length) {
      AppNotice.of(context).info(context.l10n.nothingToForward);
      return;
    }
    final canMerge =
        messages.length > 1 &&
        (matrix == null || messages.every((m) => m.mediaUrl.isEmpty));
    final merge = canMerge
        ? await _pickForwardMode(anchor, globalAnchor: globalAnchor)
        : false;
    if (!mounted || merge == null) return;
    final transcript = merge
        ? formatQuotedTranscript(messages.map(_transcriptItemFor).toList())
        : null;
    final ok = matrix != null
        ? await forwardMatrixMessages(
            context,
            matrix,
            messages,
            transcript: transcript,
          )
        : await _pickTargetAndForward(
            transcript == null
                ? [for (final m in messages) m.body]
                : [transcript],
            selectionCount: messages.length,
          );
    if (ok && mounted) _clearSelection();
  }

  /// `true` = merge, `false` = separate, `null` = cancelled.
  Future<bool?> _pickForwardMode(BuildContext anchor, {Rect? globalAnchor}) {
    final l10n = context.l10n;
    return pickOption(
      anchor,
      globalAnchor: globalAnchor,
      title: l10n.forward,
      options: const [true, false],
      leading: (merge) =>
          Icon(merge ? Icons.merge_type : Icons.view_agenda_outlined),
      label: (merge) => merge ? l10n.forwardMerged : l10n.forwardSeparately,
      subtitle: (merge) =>
          merge ? l10n.forwardMergedSummary : l10n.forwardSeparatelySummary,
    );
  }

  /// Optional comment for XEP-0297 outer message. Null = cancelled.
  Future<String?> _askForwardComment({required bool multiple}) async {
    final l10n = context.l10n;
    final controller = TextEditingController();
    final comment = await showAdaptiveForm<String>(
      context: context,
      builder: (ctx) => AdaptiveDialog(
        title: Text(l10n.forward),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 4,
          minLines: 2,
          decoration: InputDecoration(hintText: l10n.forwardCommentHint),
          textInputAction: TextInputAction.newline,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: Text(multiple ? l10n.nextAction : l10n.sendAction),
          ),
        ],
      ),
    );
    controller.dispose();
    return comment;
  }

  /// Multi-select resend: target picker, then send on the destination track.
  Future<bool> _pickTargetAndForward(
    List<String> items, {
    required int selectionCount,
  }) async {
    if (!mounted || items.isEmpty) return false;
    final selection = await pickForwardTargets(
      context,
      selectionCount: selectionCount,
      subtitle: context.l10n.forwardSubtitle,
    );
    if (selection == null || !mounted) return false;
    final actions = _vm.xmpp!;
    final l = context.l10n;
    return forwardSelection(
      context,
      selection,
      preview: items.join('\n'),
      forward: (ctx, key) async => _forwardResult(
        await actions.forwardToChat(
          l10n: l,
          confirm: sendConfirmation(ctx, chatJid: key),
          items: items,
          targetKey: key,
        ),
        items.length,
        l,
      ),
    );
  }

  /// Long-press XEP-0297: target picker, optional comment, then send.
  Future<bool> _pickTargetAndForwardStanza(
    List<({ChatMessage message, String body})> items, {
    required int selectionCount,
  }) async {
    if (!mounted || items.isEmpty) return false;
    final selection = await pickForwardTargets(
      context,
      selectionCount: selectionCount,
      subtitle: context.l10n.forwardStanzaSubtitle,
    );
    if (selection == null || !mounted) return false;
    final comment = await _askForwardComment(
      multiple: selection.single == null,
    );
    if (comment == null || !mounted) return false;
    final actions = _vm.xmpp!;
    final l = context.l10n;
    return forwardSelection(
      context,
      selection,
      plaintext: true,
      preview: [
        if (comment.isNotEmpty) comment,
        for (final item in items) item.body,
      ].join('\n'),
      forward: (ctx, key) async => _forwardResult(
        await actions.forwardStanzaToChat(
          items: items,
          targetKey: key,
          comment: comment,
        ),
        items.length,
        l,
      ),
    );
  }

  BatchResult _forwardResult(
    ChatForwardResult result,
    int total,
    AppLocalizations l10n,
  ) {
    final destPeer = result.destPeer;
    if (result.blocked) {
      return BatchResult(
        BatchStatus.failed,
        l10n.unblockBeforeForward(destPeer),
      );
    }
    final outcome = result.outcome;
    if (outcome == null) return const BatchResult(BatchStatus.cancelled);
    if (!outcome.ok) {
      final text = result.refusedEncrypted
          ? l10n.cannotForwardEncrypted
          : result.storageFailed
          ? l10n.forwardSaveFailed(outcome.forwarded, total)
          : l10n.forwardedPartialThenStopped(
              outcome.forwarded,
              total,
              destPeer,
            );
      return BatchResult(
        result.storageFailed || outcome.forwarded > 0
            ? BatchStatus.partial
            : BatchStatus.failed,
        text,
      );
    }
    return const BatchResult(BatchStatus.submitted);
  }

  List<ChatMessage> _selectedMessages(List<String> ids) {
    final list =
        ref.read(messagesProvider(widget.chatJid)).value ??
        const <ChatMessage>[];
    final byId = {for (final m in _visibleMessages(list)) m.eventId: m};
    return [for (final id in ids) ?byId[id]];
  }

  List<QuotedTranscriptItem> _transcriptItemsForIds(List<String> ids) => [
    for (final m in _selectedMessages(ids))
      if (!m.retracted && m.body.trim().isNotEmpty) _transcriptItemFor(m),
  ];

  QuotedTranscriptItem _transcriptItemFor(ChatMessage m) {
    final isGroup = _ui.isGroup;
    final peerLabel =
        ref.read(conversationProvider(widget.chatJid))?.conversationName ??
        _peerJid;
    return QuotedTranscriptItem(
      id: m.eventId,
      body: m.body,
      timestamp: m.timestamp,
      senderKey: m.incoming ? m.sender : '__me__',
      senderLabel: m.incoming
          ? (isGroup ? (occupantNick(m.sender) ?? m.sender) : peerLabel)
          : _transcriptSelfLabel(),
    );
  }

  String _transcriptSelfLabel() =>
      accountHub.session(_chatRef.accountId)?.account.label ?? context.l10n.you;

  /// Asks before a retraction. Gajim does the same: it cannot be undone, and
  /// it is not a guaranteed removal.
  Future<bool> _confirmRetract() async {
    final l10n = context.l10n;
    final ok = await showAdaptiveForm<bool>(
      size: FormSize.confirmation,
      context: context,
      builder: (ctx) => AdaptiveDialog(
        title: Text(l10n.retractConfirmTitle),
        content: Text(l10n.retractConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.retractMessage),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// Retracts the selected messages that we sent.
  Future<void> _deleteSelection() async {
    if (!mounted) return;
    if (!await _confirmRetract()) return;
    if (!mounted) return;
    final notices = AppNotice.of(context);
    final result = await _vm.deleteMineByIds(List<String>.from(_selection));
    if (!mounted) return;
    final l10n = context.l10n;
    if (result.mine == 0) {
      notices.warning(l10n.onlyOwnMessagesRetractable);
      return;
    }
    if (result.deleted < result.mine) {
      notices.error(l10n.retractedPartial(result.deleted, result.mine));
    }
    _clearSelection();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tg = context.appColors;
    final l10n = context.l10n;
    _syncVisibility();
    final translations = chatTranslationsProvider(widget.chatJid);
    final hidden = ref.watch(
      translations.select((c) => c.bar.state == TranslationBar.hidden),
    );
    if (!hidden) {
      final language = Localizations.localeOf(context).languageCode;
      ref.listen(chatLanguageProfileProvider(language), (_, next) {
        if (next.asData?.value != null) _scheduleTranslations();
      });
    }
    ref.listen(translations.select((c) => c.bar.state), (_, next) {
      if (next == TranslationBar.idle || next == TranslationBar.enabled) {
        _scheduleTranslations();
      }
    });
    ref.listen(translations.select((c) => c.failure), (_, failure) {
      if (failure == null || !_active || !canReadTranscript(context)) return;
      if (failure.automatic) {
        AppNotice.of(context)
            .error(l10n.autoTranslationFailed, retry: _translations.retry);
      } else {
        AppNotice.of(context).error(l10n.translationFailed('${failure.error}'));
      }
    });
    _translations.pause();
    final ui = ref.watch(chatViewModelProvider(widget.chatJid));
    final messages = ref.watch(messagesProvider(widget.chatJid));
    final activities = _showRoomActivity
        ? ref.watch(roomActivityProvider(widget.chatJid)).value
        : null;
    final history = _showCallHistory
        ? ref.watch(callHistoryProvider(widget.chatJid)).value
        : null;
    _renderedLatest = messages.value?.reversed
        .where((m) => m.queueToken == null)
        .firstOrNull;
    final threadsOn =
        _vm.isMatrix ||
        (_vm.xmpp != null && ref.watch(showThreadFeatureProvider));
    // Turning the pref on mid-chat must seed a composer thread, or the user
    // never gets a + to tap.
    ref.listen(showThreadFeatureProvider, (previous, next) {
      if (_vm.isMatrix) return;
      if (!next) {
        _clearThread();
        _userSelectedThread = false;
      } else if (previous != true) {
        _updateThreadFromLastMessage();
      }
    });
    if (!_vm.isMatrix && threadsOn) {
      ref.listen(followThreadInChannelProvider, (_, follow) {
        if (!_ui.isGroup ||
            _userSelectedThread ||
            _input.text.trim().isNotEmpty) {
          return;
        }
        if (follow) {
          _updateThreadFromLastMessage();
        } else if (messages.value?.lastOrNull?.incoming == true) {
          _setAutomaticThread('');
        }
      });
    }
    // Only the outgoing row can consume a pending send. A concurrent
    // incoming message or receipt must not trigger a jump.
    ref.listen(messagesProvider(widget.chatJid), (previous, next) {
      final latest = next.value?.lastOrNull;
      if (threadsOn &&
          !_vm.isMatrix &&
          latest != null &&
          latest.id != previous?.value?.lastOrNull?.id) {
        _updateThreadFromLastMessage();
      }
      if (!_followNewest) return;
      if (latest == null ||
          latest.incoming ||
          latest.id == previous?.value?.lastOrNull?.id) {
        return;
      }
      _followNewest = false;
      _followToBottom();
    });
    final attachEnabled =
        ref.watch(uploadAvailableProvider(widget.chatJid)).value ?? false;
    final chatRow = ref.watch(conversationProvider(widget.chatJid));
    final title = chatRow?.conversationName ?? _peerJid;
    final desktop = AppLayout.isDesktop;
    // Read before the inner Scaffold consumes the keyboard insets.
    final visibleHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).vertical;
    final stickerHeight = (visibleHeight * .45).clamp(180.0, 280.0);
    final toolbarHeight = AppDimens.chatToolbarHeight(context);
    final scrollButton = !_selectionMode && !_atBottom
        ? ChatScrollButton(
            returning: _returnOffset != null,
            hasUnreadDivider:
                (chatRow?.unreadCount ?? 0) > 0 &&
                _transcript?.unreadIndex != null,
            onReturn: _returnToPreviousPosition,
            onUnread: _jumpToRow,
            onLatest: _followToBottom,
          )
        : null;
    final topicBanner =
        ui.isGroup && (ui.room?.subject?.trim().isNotEmpty ?? false)
        ? ChatTopicBanner(
            chatJid: widget.chatJid,
            subject: ui.room!.subject!.trim(),
          )
        : null;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final mobileBottomInset = keyboardOpen
        ? 0.0
        : MediaQuery.paddingOf(context).bottom;

    Widget transcriptContent(EdgeInsets listPadding) => ChatTranscript(
      chatKey: widget.chatJid,
      messages: messages,
      topic: desktop ? topicBanner : null,
      scrollButton: desktop ? scrollButton : null,
      resolve: (list) {
        final TranscriptSource source = (
          messages: list,
          thread: _lockThread ? _currentThreadId : null,
          history: history ?? const [],
          activities: activities ?? const [],
          readAt: chatRow?.lastReadAt,
          unreadCount: chatRow?.unreadCount ?? 0,
          loadingOlder: _loadingOlder,
        );
        if (_transcript?.source != source ||
            _transcript?.readId != chatRow?.lastReadId) {
          _transcript = Transcript(
            source,
            _visibleMessages(list),
            readId: chatRow?.lastReadId,
          );
        }
        final transcript = _transcript!;
        if (transcript.rows.isEmpty) {
          final focus = _focusMessageAnchor;
          if (!_didInitialScroll && focus != null) {
            _didInitialScroll = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) unawaited(_missingFocus(focus));
            });
          }
          return transcript;
        }
        if (!_didInitialScroll) {
          _ensureInitialScroll();
        } else if ((!_lockThread || !_vm.isMatrix) && _routeVisible) {
          _scheduleReadCheck();
        }
        return transcript;
      },
      listBuilder: (transcript, incoming, originals) {
        _incomingTranslations = incoming;
        _scheduleTranslations();
        return ChatMessageList(
          chatKey: widget.chatJid,
          canViewRetracted: _vm.isMatrix,
          transcript: transcript,
          onSwipeReply: _startReply,
          showThreadFeature: threadsOn,
          scroll: _scroll,
          padding: listPadding,
          onReact: _toggleReaction,
          onMenu: _showMessageMenu,
          onLongSelect: _longPressMessage,
          onSecondaryMenu: _showMessageSecondaryMenu,
          onToggleSelected: _toggleSelected,
          onMentionNick: _mentionOccupant,
          onOccupantAvatarLongPress: _openMemberActions,
          onPrivateAvatar: _addressPrivately,
          selectionMode: _selectionMode,
          selectedIds: _selection,
          incomingTranslations: incoming,
          outgoingOriginals: originals,
          unreadDividerKey: _unreadDividerKey,
          focusMessageAnchor: _focusMessageAnchor,
          focusMessageKey: _focusMessageKey,
          highlightMessageAnchor: _replyHighlightAnchor,
          onReplyTap: _jumpToReply,
          onForwardTap: (jid, roomStanzaId) =>
              unawaited(_openForwardOrigin(jid, roomStanzaId: roomStanzaId)),
          isGroup: ui.isGroup,
          groupReads: ui.isGroup && (_vm.isMatrix || ui.mucEncryptable),
          room: ui.room,
          highlightNicks: highlightNicksFor(
            mucNick: ui.mucNick,
            chatKey: widget.chatJid,
          ),
          peerName: title,
          selfNick: ui.mucNick,
        );
      },
    );

    final banners = ChatBanners(
      chat: _chatRef,
      onProfile: _openChatProfile,
      onPinned: _showPinned,
      topic: desktop ? null : topicBanner,
    );
    final reply = _replyingTo;
    final editing = _editing;
    final composer = ChatComposerPanel(
      desktop: desktop,
      ui: editing == null
          ? ui
          : ui.copyWith(privateRecipient: editing.recipient),
      selectionMode: _selectionMode,
      onCancelKeyLookup: _vm.cancelKeyLookup,
      onClearRecipient: () {
        if (_editing != null) {
          setState(() => _editing = null);
          return;
        }
        if (_input.text.isNotEmpty || _ui.sending || _ui.pickingFile) {
          AppNotice.of(context).error(context.l10n.composerAlreadyInUse);
          return;
        }
        _clearReply();
        _clearThread();
        if (_ui.privateRecipient?.verified == false) _vm.onInputChanged('');
        _vm.setPrivateRecipient(null);
      },
      onJoin: _joinRoom,
      joinFailure: _vm.xmpp?.rejoinFailure,
      thread: threadsOn && (!_vm.isMatrix || _lockThread)
          ? (
              id: _currentThreadId,
              locked: _lockThread,
              onTap: _lockThread ? _unlockThread : _newThread,
              clear: _clearThread,
            )
          : null,
      reply: reply == null
          ? null
          : ReplyPreview(
              author: reply.author,
              body: reply.body,
              onCancel: _clearReply,
              onTap: () => _jumpToReply(reply.id),
            ),
      editor: editing == null
          ? null
          : EditComposer(
              key: ValueKey(('edit-composer', editing.id)),
              desktop: desktop,
              initialText: editing.body,
              onSubmit: _submitCorrection,
              onCancel: () => setState(() => _editing = null),
            ),
      input: ChatInputBar(
        key: const ValueKey('message-composer'),
        desktop: desktop,
        availableHeight: visibleHeight - (_stickersOpen ? stickerHeight : 0),
        controller: _input,
        focusNode: _focus,
        onChanged: _vm.onInputChanged,
        sendPhase: _preparingBody ? ComposerSendPhase.preparing : ui.sendPhase,
        onSend: _send,
        onSchedule:
            reply == null &&
                ui.mucPmNick == null &&
                !(_threadsEnabled && _currentThreadId.isNotEmpty)
            ? _schedule
            : null,
        onAttach: (action) => unawaited(_attach(action, ui.privateRecipient)),
        onVoice: _sendVoice,
        onPaste: () => _paste(textFallback: true),
        onStickers: _toggleStickers,
        stickersOpen: _stickersOpen,
        attachEnabled: attachEnabled,
        onEditLast: _editLastMessage,
        onReplyCycle: _cycleReply,
        onEscape: _onComposerEscape,
      ),
      stickersOpen: _stickersOpen,
      stickers: SizedBox(
        height: stickerHeight,
        child: StickerPanel(
          key: ValueKey(_vm.stickerLibrary),
          library: _vm.stickerLibrary,
          desktop: desktop,
          packs: _stickerPacks,
          onInsert: _insertText,
          asImage: _nextAsImage ?? ref.watch(stickersAsImagesProvider),
          onModeChanged: (value) => setState(() => _nextAsImage = value),
          onSend: _sendSticker,
          onAdd: _addStickerFromFile,
          onLoadPackItem: _vm.stickerPackItemBytes,
          onSavePackItem: (bytes) =>
              unawaited(_saveStickerBytes(bytes, stickerMimeType(bytes))),
          onImportPack: _vm.isMatrix
              ? null
              : () => unawaited(_importStickerPack()),
          onPublishAlbum: _vm.isMatrix ? null : _publishStickerAlbum,
          onRemovePack: (record) => unawaited(_removeStickerPack(record)),
          onSharePack: (record) => unawaited(_shareStickerPack(record)),
        ),
      ),
    );

    Widget withWallpaper(Widget content) => Stack(
      fit: StackFit.expand,
      children: [
        ChatWallpaper(
          chat: _chatRef,
          base: scheme.surface,
          accent: scheme.primary,
        ),
        content,
      ],
    );

    Widget dropTarget(Widget child) => DropTarget(
      onDragEntered: (_) {
        if (ui.needsRoomJoin || _draggingFile) return;
        setState(() => _draggingFile = true);
      },
      onDragExited: (_) {
        if (!_draggingFile) return;
        setState(() => _draggingFile = false);
      },
      onDragDone: (details) => unawaited(_onFilesDropped(details)),
      child: child,
    );

    // Telegram ChatAction mode: back clears selection. Monocles: back also
    // leaves "only this thread" before leaving the chat.
    Widget conversation(Widget? membersToggle) => PopScope(
      canPop: !_selectionMode && !_lockThread,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selectionMode) {
          _clearSelection();
        } else if (_lockThread) {
          _unlockThread();
        }
      },
      child: Stack(
        children: [
          Scaffold(
            extendBodyBehindAppBar: !desktop,
            // The scaffold lays this slot out against both conversation edges,
            // independently of the transcript and its wallpaper.
            bottomNavigationBar: desktop
                ? ColoredBox(
                    color: ChatInputBar.desktopSurfaceColor(scheme),
                    child: dropTarget(composer),
                  )
                : null,
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(toolbarHeight),
              child: LayoutBuilder(
                builder: (_, box) => ChatHeader(
                  chat: _chatRef,
                  title: title,
                  compact: box.maxWidth < 740,
                  toolbarHeight: toolbarHeight,
                  membersToggle: membersToggle,
                  onProfile: _openChatProfile,
                  onSearch: _openInChatSearch,
                  onPinned: _showPinned,
                  onShowTranslationBar: hidden
                      ? () => restoreTranslationBar(context, _translations)
                      : null,
                  selection: _selectionMode
                      ? (
                          count: _selection.length,
                          clear: _clearSelection,
                          copy: _copySelectedMessages,
                          forward: _forwardSelection,
                          retract: _deleteSelection,
                        )
                      : null,
                ),
              ),
            ),
            body: dropTarget(
              Stack(
                children: [
                  Positioned.fill(
                    child: desktop
                        ? withWallpaper(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                banners,
                                Expanded(
                                  child: transcriptContent(
                                    const EdgeInsets.symmetric(vertical: 8),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : withWallpaper(
                            MobileChatLayout(
                              topInset:
                                  toolbarHeight +
                                  MediaQuery.paddingOf(context).top,
                              top: KeyedSubtree(
                                key: _mobileBanners,
                                child: banners,
                              ),
                              bottom: Padding(
                                key: _mobileComposer,
                                padding: EdgeInsets.only(
                                  bottom: mobileBottomInset,
                                ),
                                child: composer,
                              ),
                              scrollButton: scrollButton,
                              transcriptBuilder: transcriptContent,
                            ),
                          ),
                  ),
                  if (_draggingFile)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: tg.pageBackground.withValues(alpha: 0.9),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.upload_outlined, size: 100),
                              const SizedBox(height: 12),
                              Text(l10n.dropFilesHere),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // Covers app bar, transcript, FAB, and input while the OS picker is up
          // so nothing behind it can be tapped or scrolled.
          if (ui.pickingFile)
            const ModalBarrier(dismissible: false, color: Color(0x66000000)),
        ],
      ),
    );
    if (!desktop) return conversation(null);
    return DesktopChatFrame(
      onSearch: _openInChatSearch,
      onFocusInput: _focus.requestFocus,
      onEscape: _selectionMode ? _clearSelection : null,
      onCopy: _selectionMode ? () => unawaited(_copySelectedMessages()) : null,
      onDelete: _selectionMode ? () => unawaited(_deleteSelection()) : null,
      child: DesktopChatColumns(
        chat: _chatRef,
        conversation: conversation,
        invite: ui.isGroup ? ui.room?.invite : null,
        members: ui.isGroup ? ui.room?.memberList(_openMemberActions) : null,
      ),
    );
  }
}
