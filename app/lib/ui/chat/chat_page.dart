// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chat page. Layout and interactions follow Telegram for Android's
// `ChatActivity` (GPL-2.0-or-later), translated to Flutter.

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mime/mime.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/platform/save_destination.dart';
import 'package:resonchat/platform/shared_files.dart';
import 'package:resonchat/platform/voice_recorder.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/state/contact_activity.dart';
import 'package:resonchat/state/conversation_encryption.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/translatable_text.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui/avatar/contact_avatar.dart';
import 'package:resonchat/ui/calls/call_button.dart';
import 'package:resonchat/ui/chat/appearance.dart';
import 'package:resonchat/ui/chat/chat_input_bar.dart';
import 'package:resonchat/ui/chat/chat_message_list.dart';
import 'package:resonchat/ui/chat/chat_nicks.dart';
import 'package:resonchat/ui/chat/chat_scroll.dart';
import 'package:resonchat/ui/chat/chat_status_banner.dart';
import 'package:resonchat/ui/chat/chat_topic_banner.dart';
import 'package:resonchat/ui/chat/chat_ui_state.dart';
import 'package:resonchat/ui/chat/chat_viewmodel.dart';
import 'package:resonchat/ui/chat/chat_wallpaper.dart';
import 'package:resonchat/ui/chat/conference_mention.dart';
import 'package:resonchat/ui/chat/conversation_profile.dart';
import 'package:resonchat/ui/chat/forward_target_sheet.dart';
import 'package:resonchat/ui/chat/matrix/event_context.dart';
import 'package:resonchat/ui/chat/matrix/message_actions.dart';
import 'package:resonchat/ui/chat/matrix/polls_page.dart';
import 'package:resonchat/ui/chat/media_attachment.dart';
import 'package:resonchat/ui/chat/message_actions.dart';
import 'package:resonchat/ui/chat/message_details.dart';
import 'package:resonchat/ui/chat/photo_editor.dart';
import 'package:resonchat/ui/chat/pinned_sheet.dart';
import 'package:resonchat/ui/chat/quoted_transcript.dart';
import 'package:resonchat/ui/chat/reaction_recents.dart';
import 'package:resonchat/ui/chat/sticker_panel.dart';
import 'package:resonchat/ui/chat/thread_identicon.dart';
import 'package:resonchat/ui/chat/thread_prefs.dart';
import 'package:resonchat/ui/chat/transcript_rows.dart';
import 'package:resonchat/ui/chat/voice_message.dart';
import 'package:resonchat/ui/chat/voice_playback.dart';
import 'package:resonchat/ui/chat/voice_preview.dart';
import 'package:resonchat/ui/chat/xmpp/chat_subscription_banner.dart';
import 'package:resonchat/ui/chats/chats_viewmodel.dart';
import 'package:resonchat/ui/chats/search.dart';
import 'package:resonchat/ui/chats/unread.dart';
import 'package:resonchat/ui/contacts/last_seen.dart';
import 'package:resonchat/ui/contacts/xmpp/subscription.dart';
import 'package:resonchat/ui/home/external_input.dart';
import 'package:resonchat/ui/home/open_chat.dart';
import 'package:resonchat/ui/motion.dart';
import 'package:resonchat/ui/profile/chat_preferences.dart';
import 'package:resonchat/ui/room/join_room_sheet.dart';
import 'package:resonchat/ui/security/xmpp/track_dialogs.dart';
import 'package:resonchat/ui/theme.dart';
import 'package:resonchat/untracker/image_metadata.dart';
import 'package:resonchat/untracker/media_metadata.dart';
import 'package:resonchat/untracker/prefs.dart';
import 'package:resonchat/untracker/untracker.dart';

class ChatPage extends ConsumerStatefulWidget {
  ChatPage({
    required this.chatJid,
    this.focusMessageAnchor,
    this.initialThreadId,
    this.initialLockThread = false,
    this.embedded = false,
  }) : super(key: ValueKey(chatJid));

  /// [ChatRef.key] (accountId + peer JID).
  final String chatJid;

  /// When set (e.g. from search), open scrolled to this message instead of
  /// unread / bottom. Same encoding as [unreadAnchorOf].
  final String? focusMessageAnchor;

  /// RFC 6121 thread to adopt on open (profile recent threads / deep link).
  final String? initialThreadId;

  /// When true with [initialThreadId], lock the list to that thread.
  final bool initialLockThread;

  /// Shown in the home shell side pane (column mode); no route stack back.
  final bool embedded;

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage>
    with WidgetsBindingObserver {
  /// Peer bare JID for XMPP (not the opaque [ChatRef.key]).
  ChatRef get _chatRef => ChatRef.tryParse(widget.chatJid)!;
  String get _peerJid => _chatRef.conversationId;

  /// Domain logic and UI state live in the view model; this State keeps only
  /// what needs a `BuildContext` or a widget controller.
  late ChatViewModel _vm;
  StreamSubscription<String>? _failureNoticeSub;
  StreamSubscription<String>? _noticeSub;

  /// Transient send/connection notice shown above the composer.
  ///
  /// Kept as an inline banner rather than a [SnackBar]: a fixed SnackBar is
  /// painted by the Scaffold over the body's floating input island and hides
  /// the composer (issue #8). Carries an optional "details" action.
  ({String message, VoidCallback? onDetails})? _notice;

  Timer? _noticeTimer;

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  var _stickersOpen = false;
  Stream<List<SavedSticker>>? _stickers;

  /// Avatar-tap @-mentions (Conversations `highlightInConference`).
  final _mentions = ConferenceMentionSession();

  bool _atBottom = true;

  /// The next appended row must pull the transcript down even if the user had
  /// scrolled up: they just sent it, and a sent bubble the user cannot see is
  /// indistinguishable from a failed send.
  ///
  /// Set before a send starts. The row is inserted into the database after the
  /// track resolves, so the old "scroll after the next frame" ran before the
  /// bubble existed and stopped at the previous bottom.
  bool _followNewest = false;

  /// Invalidates an in-flight follow animation when the user takes over or a
  /// newer follow starts. Each follow bumps this and its animation/retry loop
  /// exits as soon as the number no longer matches.
  int _followGeneration = 0;

  /// Newest row already marked read while this page is open. A scroll tick or
  /// a rebuild must not write the same marker again; the id changes only when
  /// something new actually arrived (or we sent it).
  (String, String)? _lastReadMessageId;
  ChatMessage? _renderedLatest;

  /// A local read update is in flight. New messages that land during it are
  /// picked up by the completion callback instead of racing the marker.
  bool _markingRead = false;

  /// Older MAM page in flight. The list draws a spinner above the oldest row.
  bool _loadingOlder = false;

  /// The archive reported nothing older than what we already hold.
  bool _olderExhausted = false;

  /// RSM `<first/>` from the last older-page, when that page added no row.
  String? _olderCursor;

  /// Previous scroll offset, so a fling toward the latest messages does not
  /// fetch history.
  double _lastScrollOffset = 0;

  /// Unread count for this conversation, or null while it is being read.
  ///
  /// Watched here rather than only in the chat list because the jump-to-unread
  /// button has to know about it, and the chat page is not rebuilt by the list.
  int? get _unreadCountHere =>
      ref.watch(conversationProvider(widget.chatJid))?.unreadCount;

  /// Key on the unread divider, so the jump button can scroll to exactly it.
  ///
  /// On the divider rather than on the first unread message: the divider is
  /// already in the right place, it exists exactly once, and scrolling to a row
  /// by index means guessing a pixel offset from a row height that depends on
  /// the text inside every row.
  final _unreadDividerKey = GlobalKey();

  /// Key attached to the search-focus message row.
  final _focusMessageKey = GlobalKey();

  /// Override from in-chat search; [ChatPage.focusMessageAnchor] for deep links.
  String? _focusMessageAnchor;

  /// Brief monocles-style flash after jumping from a reply card.
  String? _replyHighlightAnchor;

  String? get _activeFocusAnchor =>
      _focusMessageAnchor ?? widget.focusMessageAnchor;

  bool get _showCallHistory =>
      !_lockThread && (!_ui.isGroup || _vm.xmpp == null);

  List<TranscriptRow> _transcriptRows(List<ChatMessage> list) {
    return buildTranscriptRows(
      list,
      history: !_showCallHistory
          ? const []
          : ref.read(callHistoryProvider(widget.chatJid)).valueOrNull ??
                const [],
      readAt: ref.read(conversationProvider(widget.chatJid))?.lastReadAt,
      unreadCount: _unreadCountHere ?? 0,
      loadingOlder: _loadingOlder,
    );
  }

  /// Shared path for reply / search / unread / forward focus jumps.
  void _scrollToKeyedRow({
    required GlobalKey key,
    required int? rowIndex,
    required int rowCount,
    bool animate = true,
    VoidCallback? onDone,
  }) {
    if (rowIndex == null || rowCount <= 0) {
      onDone?.call();
      return;
    }
    scrollToRow(
      controller: _scroll,
      key: key,
      rowIndex: rowIndex,
      rowCount: rowCount,
      isMounted: () => mounted,
      animate: animate,
      onDone: onDone,
    );
  }

  void _jumpToUnread({bool animate = true, VoidCallback? onDone}) {
    final list =
        ref.read(messagesProvider(widget.chatJid)).value ??
        const <ChatMessage>[];
    final rows = _transcriptRows(list);
    _scrollToKeyedRow(
      key: _unreadDividerKey,
      rowIndex: unreadDividerIndexIn(rows),
      rowCount: rows.length,
      animate: animate,
      onDone: onDone,
    );
  }

  void _jumpToFocusMessage({bool animate = true, VoidCallback? onDone}) {
    final focus = _activeFocusAnchor;
    if (focus == null || focus.isEmpty) {
      onDone?.call();
      return;
    }
    final list = ref.read(messagesProvider(widget.chatJid)).value;
    if (list == null || list.isEmpty) {
      onDone?.call();
      return;
    }
    final rows = _transcriptRows(_visibleMessages(list));
    _scrollToKeyedRow(
      key: _focusMessageKey,
      rowIndex: focusRowIndexIn(rows, focus),
      rowCount: rows.length,
      animate: animate,
      onDone: onDone,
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.replyTargetNotFound)),
        );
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.cannotOpenForwardChat)));
      return;
    }
    // 1:1 — open only; never claim we can scroll to a private-message id.
    openChat(context, result.chatKey!);
  }

  /// Row matching [anchor] (origin-id, room stanza-id, or unreadAnchorOf key).
  ChatMessage? _messageForFocus(String? anchor) {
    if (anchor == null || anchor.isEmpty) return null;
    final list = ref.read(messagesProvider(widget.chatJid)).value;
    if (list == null) return null;
    if (_lockThread) {
      for (final m in _visibleMessages(list)) {
        if (matchesFocusAnchor(m, anchor)) return m;
      }
    }
    for (final m in list) {
      if (matchesFocusAnchor(m, anchor)) return m;
    }
    return null;
  }

  /// Monocles `scrollToReply`: jump to the XEP-0461 target, or snackbar if
  /// that message is not in the loaded transcript.
  void _jumpToReply(String replyId) {
    if (replyId.isEmpty) return;
    final found = _messageForFocus(replyId);
    if (found == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.replyTargetNotFound)));
      return;
    }
    _focusAndScrollTo(found);
  }

  /// Highlights [found] and scrolls to it (index jump, then key refine).
  ///
  /// Uses [unreadAnchorOf] so the list key matches even when [found] was
  /// looked up by room stanza-id.
  void _focusAndScrollTo(ChatMessage found, {bool animate = true}) {
    if (_lockThread &&
        found.threadId != _currentThreadId &&
        !(_vm.isMatrix && found.eventId == _currentThreadId)) {
      _unlockThread();
    }
    final anchor = unreadAnchorOf(found);
    setState(() {
      _focusMessageAnchor = anchor;
      _replyHighlightAnchor = anchor;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _jumpToFocusMessage(animate: animate);
    });
    Future<void>.delayed(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      if (_replyHighlightAnchor == anchor) {
        setState(() => _replyHighlightAnchor = null);
      }
    });
  }

  Future<void> _openInChatSearch({bool calendar = false}) async {
    final hit = await Navigator.of(context).push<SearchHit>(
      MaterialPageRoute(
        builder: (_) => SearchPage(chatJid: widget.chatJid, calendar: calendar),
      ),
    );
    if (!mounted || hit == null) return;
    final found = _messageForFocus(hit.messageAnchor);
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.replyTargetNotFound)));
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

  /// The message being corrected, or null. Held as an id rather than a row so
  /// an edit survives the list rebuilding underneath it.
  String? _editingId;
  String _editingBody = '';

  /// In-memory translations for the open chat, keyed by stanza id.
  final Map<String, BubbleTranslation> _translations = {};

  /// Translations already on the stanza whose language matches the UI.
  ///
  /// Shown in the same place as a long-press translation, without asking the
  /// user to translate again. A long-press result in [_translations] wins.
  Map<String, BubbleTranslation> _stanzaTranslations(BuildContext context) {
    final rows =
        ref.watch(messageTranslationsProvider(widget.chatJid)).value ??
        const [];
    final uiLang = Localizations.localeOf(context).languageCode;
    final byId = <String, List<TranslationDisplayRow>>{};
    for (final row in rows) {
      if (row.lang == kLocalOriginalLang) continue;
      byId.putIfAbsent(row.stanzaId, () => []).add((
        lang: row.lang,
        text: row.body,
        engine: row.engine,
        by: row.by,
      ));
    }
    final shown = <String, BubbleTranslation>{};
    for (final entry in byId.entries) {
      final match = translationMatchingUi(entry.value, uiLang);
      if (match == null) continue;
      // Direct (by empty): engine only. Peertrans: engine(nick).
      shown[entry.key] = BubbleTranslation(
        text: match.text,
        engine: match.engine,
        source: match.by,
      );
    }
    return shown;
  }

  /// Typed text kept under a message this device replaced before sending.
  Map<String, String> _outgoingOriginals() {
    final rows =
        ref.watch(messageTranslationsProvider(widget.chatJid)).value ??
        const [];
    final shown = <String, String>{};
    for (final row in rows) {
      if (row.lang != kLocalOriginalLang) continue;
      if (row.body.trim().isEmpty) continue;
      shown[row.stanzaId] = row.body;
    }
    return shown;
  }

  /// Stanza ids with a Translate request in flight.
  final Set<String> _translating = {};

  /// Front reaction row, most recent first. Loaded from prefs and updated
  /// whenever an emoji is picked from the full palette.
  List<String> _quickReactions = kQuickReactions;

  /// Database id of the text message showing a live selection, or null.
  String? _selectingMessageId;

  /// The slice Copy selection should copy. Updated without rebuilding.
  String _selectedSlice = '';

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
    _focusMessageAnchor = widget.focusMessageAnchor;
    _applyInitialThread(widget.initialThreadId, widget.initialLockThread);
    _scroll.addListener(_onScroll);
    _focus.addListener(_onComposerFocus);
    _bindViewModel();
    sharedDraft.addListener(_checkShare);
    _checkShare();
    unawaited(_loadOlderExhausted());
    unawaited(_restoreQuickReactions());
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _clearColumnFocusIfOurs();
      _updateThreadFromLastMessage();
      // A message left on the clock by an earlier disconnected send must not
      // stay there forever now that the app is running again.
      unawaited(
        _vm.reconcileStaleWaiting(reason: context.l10n.notConnectedTryAgain),
      );
    });
  }

  void _applyInitialThread(String? threadId, bool lock) {
    final id = threadId?.trim() ?? '';
    if (id.isEmpty) return;
    _currentThreadId = id;
    _currentThreadParent = '';
    _userSelectedThread = true;
    _lockThread = lock;
  }

  /// Consumes [selectedChatFocusAnchorProvider] after copying into local state.
  void _clearColumnFocusIfOurs() {
    final focus = widget.focusMessageAnchor;
    if (focus == null || focus.isEmpty) return;
    if (ref.read(selectedChatFocusAnchorProvider) == focus) {
      ref.read(selectedChatFocusAnchorProvider.notifier).state = null;
    }
    final thread = ref.read(selectedChatThreadProvider);
    if (thread != null &&
        thread.threadId == widget.initialThreadId &&
        thread.lock == widget.initialLockThread) {
      ref.read(selectedChatThreadProvider.notifier).state = null;
    }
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

  /// Attaches to the view model for [ChatPage.chatJid]: the provider build
  /// starts its subscriptions; here we only listen for what needs a snackbar.
  void _bindViewModel() {
    _vm = ref.read(chatViewModelProvider(widget.chatJid).notifier);
    if (_lockThread) {
      unawaited(_vm.matrixTimeline?.loadThread(_currentThreadId));
    }
    _draftReady = _restoreDraft(_vm);
    _stickers = _vm.watchStickers();
    _failureNoticeSub?.cancel();
    _noticeSub?.cancel();
    _failureNoticeSub = _vm.failureNotices.listen(_onFailureNotice);
    _noticeSub = _vm.notices.listen(_showNotice);
  }

  @override
  void didUpdateWidget(ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Same chat, new focus (search / forward origin while the pane stays open).
    if (widget.focusMessageAnchor != null &&
        widget.focusMessageAnchor != oldWidget.focusMessageAnchor &&
        widget.focusMessageAnchor != _focusMessageAnchor) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _clearColumnFocusIfOurs();
        final found = _messageForFocus(widget.focusMessageAnchor);
        if (found != null) {
          _didInitialScroll = true;
          _focusAndScrollTo(found);
          return;
        }
        // Messages may still be loading; keep the id for [_ensureInitialScroll].
        _didInitialScroll = false;
        _initialScrollScheduled = false;
        setState(() {
          _focusMessageAnchor = widget.focusMessageAnchor;
          _replyHighlightAnchor = widget.focusMessageAnchor;
        });
      });
    }
  }

  @override
  void deactivate() {
    accountHub.visibility.hide(widget.chatJid);
    _visibleAtLatest = null;
    super.deactivate();
  }

  void _onFailureNotice(String reason) {
    if (!mounted) return;
    _showNotice(
      context.l10n.notDelivered(reason),
      onDetails: () => _showRefusalHelp(reason),
    );
  }

  /// Shows a transient inline notice above the composer, then auto-dismisses.
  ///
  /// A SnackBar would be laid out by the Scaffold over the body's floating
  /// input island and hide the field it is warning about; the banner below the
  /// transcript cannot (issue #8). Six seconds is long enough to read a short
  /// reason and short enough to stay out of the way; the close button and the
  /// next notice both dismiss it early.
  void _showNotice(String message, {VoidCallback? onDetails}) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    setState(() => _notice = (message: message, onDetails: onDetails));
    _noticeTimer = Timer(const Duration(seconds: 6), _clearNotice);
  }

  void _clearNotice() {
    _noticeTimer?.cancel();
    _noticeTimer = null;
    if (mounted && _notice != null) setState(() => _notice = null);
  }

  /// Turns the server's error into something actionable.
  ///
  /// `auth/forbidden` in practice means the server refuses stanzas outside a
  /// mutual subscription, which is the single most common reason a fresh
  /// contact sees every message silently vanish.
  ///
  /// That guess needs the error to actually be an authorization refusal.
  /// `service-unavailable: User session not found` is the peer's server saying
  /// it has no session to hand the stanza to — the contact is offline and the
  /// server keeps no offline copy. Blaming a missing subscription for that
  /// sends the user to solve a problem they do not have.
  void _showRefusalHelp(String reason) {
    final mutual = _vm.xmpp == null
        ? null
        : ref.read(contactStateProvider(widget.chatJid)).value;
    final l10n = context.l10n;
    final notMutual =
        _vm.xmpp != null &&
        !(mutual?.isMutual ?? false) &&
        _isPolicyRefusal(reason);
    final body = notMutual
        ? l10n.messageNotDeliveredBodyNotMutual(
            reason,
            mutual?.summary(l10n) ?? l10n.subscriptionUnknown,
          )
        : l10n.messageNotDeliveredBody(reason);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.messageNotDeliveredTitle),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
  }

  /// True when the server refused the stanza on policy grounds.
  ///
  /// `DeliveryFailure.reason` is the rendered `type/condition: text` string;
  /// an authorization condition is the only one that says anything about the
  /// roster relationship.
  static bool _isPolicyRefusal(String reason) {
    final normalized = reason.toLowerCase();
    return normalized.contains('forbidden') ||
        normalized.contains('not-authorized');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTyping();
    _failureNoticeSub?.cancel();
    _noticeSub?.cancel();
    _noticeTimer?.cancel();
    _focus.removeListener(_onComposerFocus);
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    sharedDraft.removeListener(_checkShare);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// AppBar subtitle: typing, or presence plus last-seen when every resource
  /// is idle (XEP-0319).
  String _peerStatusSubtitle(
    BuildContext context,
    String name,
    TypingState peerTyping, {
    required String status,
  }) {
    final l10n = context.l10n;
    return switch (peerTyping) {
      TypingState.composing => l10n.contactIsTyping(name),
      TypingState.paused => l10n.contactStoppedTyping(name),
      TypingState.inactive => status,
    };
  }

  Future<void> _loadOlderExhausted() async {
    final exhausted = await _vm.timeline.olderHistoryExhausted();
    if (!mounted) return;
    setState(() => _olderExhausted = exhausted);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    // Reverse list: newest sits at minScrollExtent (pixels ≈ 0).
    final distance = position.pixels - position.minScrollExtent;
    final atBottom = distance < 80;
    if (atBottom != _atBottom) setState(() => _atBottom = atBottom);
    // Reaching the newest row is what "read" means while the chat is open.
    // Without this the unread badge and divider survived until the page was
    // left, so a reply the user was looking at still counted as unread.
    if (atBottom) _markReadIfVisible();

    // Toward older increases pixels (away from min / latest).
    final towardOlder = position.pixels > _lastScrollOffset + 0.5;
    _lastScrollOffset = position.pixels;
    // Oldest edge is maxScrollExtent under reverse.
    final atOldest = position.pixels >= position.maxScrollExtent - 48;
    if (atOldest && towardOlder) unawaited(_maybeLoadOlder());
  }

  void _stopTyping() {
    if (accountHub.session(_chatRef.accountId) != null) {
      unawaited(_vm.publishComposerChatState(composerEmpty: true));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _stopTyping();
    }
    if (state == AppLifecycleState.resumed) _scheduleReadCheck();
  }

  // null means covered. A visible page can still be reading history or
  // a single thread. In that case new room messages must count as unread.
  bool? _visibleAtLatest;

  void _syncVisibility() {
    final latest = _routeVisible ? _atBottom && !_lockThread : null;
    if (latest == _visibleAtLatest) return;
    _visibleAtLatest = latest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _visibleAtLatest != latest) return;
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _markReadIfVisible());
  }

  // A filtered thread, covered route or background tab cannot acknowledge
  // the rest of the conversation.
  void _markReadIfVisible() {
    if (!mounted ||
        _markingRead ||
        !_didInitialScroll ||
        _lockThread ||
        !_scroll.hasClients ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        !_routeVisible) {
      return;
    }
    final position = _scroll.position;
    if (position.pixels - position.minScrollExtent >= 80) return;
    if (!_atBottom) setState(() => _atBottom = true);
    final latest = _renderedLatest;
    if (latest == null) return;
    final newest = (latest.id, latest.serverId);
    if (_lastReadMessageId == newest) return;
    _lastReadMessageId = newest;
    _markingRead = true;
    unawaited(
      _vm.markRead(latest).whenComplete(() {
        _markingRead = false;
        // A message can land while the marker is being written; the id check
        // keeps this from repeating unless the newest row really changed.
        if (mounted) _markReadIfVisible();
      }),
    );
  }

  /// A finger on the transcript wins over an auto-follow animation, otherwise
  /// the two fight and the list feels stuck. Older-page loading still gets the
  /// same notification through [ScrollUpdateNotification].
  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _cancelFollow();
    }
    return _onOlderPull(notification);
  }

  /// A downward drag while already on the oldest row (visual top). Clamped
  /// scrolling does not move [ScrollPosition.pixels], so the offset listener
  /// never sees it. Under reverse, oldest is near [maxScrollExtent].
  bool _onOlderPull(ScrollNotification notification) {
    if (notification is! ScrollUpdateNotification) return false;
    final metrics = notification.metrics;
    if (metrics.pixels < metrics.maxScrollExtent - 48) {
      return false;
    }
    final dy = notification.dragDetails?.delta.dy ?? 0;
    if (dy > 0) unawaited(_maybeLoadOlder());
    return false;
  }

  /// One page of older messages (Conversations `PAGE_SIZE`) when the user
  /// has reached the top and the server still has some.
  Future<void> _maybeLoadOlder() async {
    if (_loadingOlder || _olderExhausted || !mounted) return;
    final list = ref.read(messagesProvider(widget.chatJid)).value;
    if (list == null || list.isEmpty) return;
    final oldest = list.first;
    final beforeMax = _scroll.hasClients
        ? _scroll.position.maxScrollExtent
        : 0.0;
    final beforeOffset = _scroll.hasClients ? _scroll.offset : 0.0;
    _loadingOlder = true;
    setState(() {});
    final result = await _vm.timeline.loadOlder(
      end: oldest.timestamp,
      beforeId: _olderCursor,
    );
    if (!mounted) return;
    // Storage of the page is asynchronous, so "did the list grow?" is not a
    // reliable signal. Trust the archive: complete, or an empty page, means
    // there is nothing older. A cursor that moved still lets the next pull
    // ask for the page before this one.
    if (result != null && result.first != null && result.first!.isNotEmpty) {
      _olderCursor = result.first;
    }
    final exhausted = result != null && (result.complete || result.count == 0);
    setState(() {
      _loadingOlder = false;
      if (exhausted) _olderExhausted = true;
    });
    if (exhausted) unawaited(_vm.timeline.setOlderHistoryExhausted(true));
    _keepScrollAnchor(beforeMax, beforeOffset);
  }

  /// Older rows grow the reverse list at max extent. Shift the offset by that
  /// growth so the message the user was reading stays put.
  void _keepScrollAnchor(double beforeMax, double beforeOffset) {
    var tries = 0;
    void adjust() {
      if (!mounted || !_scroll.hasClients) return;
      final delta = _scroll.position.maxScrollExtent - beforeMax;
      if (delta > 8) {
        // At the latest end (≈ min), growth above should not drag us away.
        if (beforeOffset <= _scroll.position.minScrollExtent + 80) {
          _lastScrollOffset = _scroll.offset;
          return;
        }
        final target = beforeOffset + delta;
        _scroll.jumpTo(
          target.clamp(
            _scroll.position.minScrollExtent,
            _scroll.position.maxScrollExtent,
          ),
        );
        _lastScrollOffset = _scroll.offset;
        return;
      }
      if (tries++ < 4) {
        WidgetsBinding.instance.addPostFrameCallback((_) => adjust());
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => adjust());
  }

  /// Newest end (reverse list: [ScrollPosition.minScrollExtent]).
  void _scrollToLatest({bool animate = true, VoidCallback? onDone}) {
    final generation = ++_followGeneration;
    scrollToLatest(
      controller: _scroll,
      isMounted: () => mounted && generation == _followGeneration,
      animate: animate,
      onDone: () {
        if (!mounted || generation != _followGeneration) return;
        if (!_atBottom) setState(() => _atBottom = true);
        _markReadIfVisible();
        onDone?.call();
      },
    );
  }

  void _followToBottom() => _scrollToLatest(animate: true);

  /// Stops a follow that is still animating: the user's finger wins.
  void _cancelFollow() {
    _followGeneration++;
    _followNewest = false;
  }

  /// Open: focus message → unread divider → already at latest (reverse list).
  ///
  /// Call only once per open (not from every [build]).
  void _ensureInitialScroll() {
    if (_didInitialScroll || _initialScrollScheduled) return;
    _initialScrollScheduled = true;
    void place({required int attempt}) {
      if (!mounted || _didInitialScroll) return;
      if (!_scroll.hasClients) {
        if (attempt < 48) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => place(attempt: attempt + 1),
          );
        } else {
          _didInitialScroll = true;
        }
        return;
      }
      final focus = _activeFocusAnchor;
      if (focus != null) {
        final list = ref.read(messagesProvider(widget.chatJid)).value;
        if (list == null) {
          if (attempt < 48) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => place(attempt: attempt + 1),
            );
          } else {
            _didInitialScroll = true;
          }
          return;
        }
        final found = _messageForFocus(focus);
        if (found != null) {
          final resolved = unreadAnchorOf(found);
          if (resolved != _focusMessageAnchor) {
            setState(() {
              _focusMessageAnchor = resolved;
              _replyHighlightAnchor = resolved;
            });
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => place(attempt: attempt + 1),
            );
            return;
          }
          _didInitialScroll = true;
          if (_atBottom) setState(() => _atBottom = false);
          _jumpToFocusMessage(animate: false);
          return;
        }
        _didInitialScroll = true;
        unawaited(_missingFocus(focus));
        return;
      }
      _didInitialScroll = true;
      final list =
          ref.read(messagesProvider(widget.chatJid)).value ??
          const <ChatMessage>[];
      final rows = _transcriptRows(list);
      if (unreadDividerIndexIn(rows) != null) {
        if (_atBottom) setState(() => _atBottom = false);
        _jumpToUnread(animate: false, onDone: _markReadIfVisible);
        return;
      }
      // Reverse list opens at latest; only correct a stale non-zero offset.
      if (_scroll.position.pixels - _scroll.position.minScrollExtent > 1) {
        _scrollToLatest(animate: false);
      } else {
        _markReadIfVisible();
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => place(attempt: 0));
  }

  /// A late disk read must never overwrite input or follow a chat switch.
  late Future<void> _draftReady;
  void _checkShare() {
    if (sharedDraft.value?.key != widget.chatJid) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _draftReady;
      final draft = sharedDraft.value;
      if (!mounted ||
          draft == null ||
          draft.key != widget.chatJid ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      sharedDraft.value = null;
      _vm.setMucPmNick(null);
      setState(() {
        _replyingTo = null;
        _editingId = null;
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
    final draft = await owner.loadDraft();
    if (!mounted || owner != _vm || _input.text.isNotEmpty || draft == null) {
      return;
    }
    _input.text = draft;
  }

  void _showNotSent(String reason) {
    if (!mounted) return;
    _showNotice(context.l10n.notSent(reason));
  }

  void _onComposerFocus() {
    if (_focus.hasFocus && _stickersOpen && mounted) {
      setState(() => _stickersOpen = false);
    }
  }

  void _toggleStickers() {
    final next = !_stickersOpen;
    setState(() => _stickersOpen = next);
    if (next) _focus.unfocus();
  }

  void _insertStickerText(String text) {
    final value = _input.value;
    final start = value.selection.start < 0
        ? value.text.length
        : value.selection.start;
    final end = value.selection.end < 0
        ? value.text.length
        : value.selection.end;
    final next = value.text.replaceRange(start, end, text);
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    _vm.onInputChanged(next);
  }

  String _stickerSaveLabel(StickerSave saved) {
    final l10n = context.l10n;
    return saved.hashMatched ? l10n.stickerAlreadySaved : l10n.stickerSaved;
  }

  bool _canSaveSticker(ChatMessage message) {
    if (message.retracted) return false;
    if (!mediaStore.existsSync(message.localPath)) return false;
    final name = message.mediaName.isNotEmpty
        ? message.mediaName
        : message.localPath;
    return isImageMime(message.mediaMime, name);
  }

  /// Copies an already-downloaded image into this account's stickers.
  ///
  /// The send links stay empty. They are written only when this account
  /// sends the sticker.
  Future<void> _saveMessageSticker(ChatMessage message) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await mediaStore.readBytes(message.localPath);
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty || !_canSaveSticker(message)) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.stickerSaveFailed(l10n.unknownReason))),
        );
        return;
      }
      final mime = message.mediaMime.toLowerCase().startsWith('image/')
          ? message.mediaMime
          : (lookupMimeType(
                  message.mediaName.isNotEmpty
                      ? message.mediaName
                      : message.localPath,
                ) ??
                'image/png');
      final saved = await _vm.saveStickerImage(bytes, mime);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(_stickerSaveLabel(saved))));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.stickerSaveFailed('$e'))),
      );
    }
  }

  Future<void> _addStickerFromFile() async {
    if (_ui.pickingFile) return;
    _vm.setPickingFile(true);
    await WidgetsBinding.instance.endOfFrame;
    PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(type: FileType.image);
    } finally {
      _vm.setPickingFile(false);
    }
    if (!mounted || picked == null) return;
    final bytes = await picked.readAsBytes();
    if (!mounted || bytes.isEmpty) return;
    final mime = lookupMimeType(picked.name) ?? 'image/png';
    if (!isImageMime(mime, picked.name)) return;
    try {
      final saved = await _vm.saveStickerImage(bytes, mime);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_stickerSaveLabel(saved))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.stickerSaveFailed('$e'))),
      );
    }
  }

  Future<void> _sendSticker(SavedSticker sticker) async {
    if (_ui.sending) return;
    _followNewest = true;
    final result = await _vm.sendSticker(
      sticker,
      threadId: _vm.isMatrix ? _currentThreadId : '',
      confirm: sendConfirmation(context),
      l10n: context.l10n,
    );
    if (!mounted) return;
    if (result.uploadUnavailable) {
      _followNewest = false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.httpUploadUnavailable)),
      );
      return;
    }
    final error = result.error;
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.uploadFailed(error))));
    } else if (result.failureReason != null) {
      _showNotSent(result.failureReason!);
    }
    // The row is inserted before this returns; the provider listener animates
    // once it is laid out. Only a send that left no row must drop the flag.
    if (!result.queued && !result.sent) _followNewest = false;
  }

  Future<void> _showAttachMenu() async {
    final l10n = context.l10n;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(l10n.attachImages),
              onTap: () => Navigator.pop(ctx, 'image'),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file),
              title: Text(l10n.attachFiles),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
            ListTile(
              leading: const Icon(Icons.location_on_outlined),
              title: Text(l10n.attachLocation),
              onTap: () => Navigator.pop(ctx, 'location'),
            ),
            ListTile(
              leading: const Icon(Icons.paste),
              title: Text(l10n.pasteAttachment),
              onTap: () => Navigator.pop(ctx, 'paste'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'paste') {
      await _paste();
    } else if (choice == 'image') {
      await _attachImages();
    } else if (choice == 'file') {
      await _attachFile();
    } else if (choice == 'location') {
      await _shareLocation();
    }
  }

  Future<void> _attachImages() => _pickAndSendAttachments(type: FileType.image);

  Future<void> _attachFile() => _pickAndSendAttachments();

  Future<void> _shareLocation() async {
    final point = await showDialog<GeoPoint>(
      context: context,
      builder: (_) => const _LocationInputDialog(),
    );
    if (point == null || !mounted) return;
    _input.value = TextEditingValue(
      text: point.toGeoUri(),
      selection: TextSelection.collapsed(offset: point.toGeoUri().length),
    );
    _vm.onInputChanged(_input.text);
    await _send();
  }

  Future<void> _pickAndSendAttachments({FileType type = FileType.any}) async {
    final ui = _ui;
    if (ui.sending || ui.pickingFile) return;
    // Button is disabled when upload is unavailable; keep this as a guard.
    if (!await _vm.isUploadAvailable()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.httpUploadUnavailable)),
      );
      return;
    }
    _vm.setPickingFile(true);
    // Paint the barrier before the native picker steals the next frame.
    await WidgetsBinding.instance.endOfFrame;
    List<PlatformFile> picked = const [];
    try {
      // monocles allows several attachments at once; queue them sequentially
      // so each keeps its own bubble, upload progress and failure state.
      picked = await FilePicker.pickFiles(type: type);
    } finally {
      _vm.setPickingFile(false);
    }
    if (!mounted || picked.isEmpty) return;
    for (final file in picked) {
      if (!mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted || bytes.isEmpty) continue;
      await _prepareAndSend(Uint8List.fromList(bytes), file.name);
    }
  }

  Future<void> _prepareAndSend(Uint8List bytes, String name) async {
    final owner = _vm;
    final mime = lookupMimeType(name, headerBytes: bytes);
    if (const {'image/jpeg', 'image/png', 'image/webp'}.contains(mime)) {
      final result = await showDialog<PreparedPhoto>(
        context: context,
        builder: (_) => PhotoEditor((bytes: bytes, name: name)),
      );
      if (!mounted || result == null || owner != _vm) return;
      bytes = result.bytes;
      name = result.name;
    }
    final cleaned = await _prepareMedia(bytes);
    if (mounted && owner == _vm && cleaned != null) {
      await _uploadAndSend(cleaned, fileName: name);
    }
  }

  void _insertText(String text) {
    final selection = _input.selection;
    final start = selection.isValid ? selection.start : _input.text.length;
    final next = _input.text.replaceRange(
      start,
      selection.isValid ? selection.end : start,
      text,
    );
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    _vm.onInputChanged(next);
  }

  Future<void> _paste({bool textFallback = false}) async {
    final owner = _vm;
    final List<XFile> files;
    try {
      files = await clipboardFiles();
    } on PlatformException {
      if (mounted) _showNotice(context.l10n.shareFailed);
      return;
    }
    if (!mounted || owner != _vm) return;
    if (files.isNotEmpty) return _confirmFiles(files);
    if (textFallback) {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (mounted && owner == _vm && data?.text != null) {
        _insertText(data!.text!);
      }
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.clipboardEmpty)));
    }
  }

  /// Uploads [bytes] and sends them as a file message.
  ///
  /// Shared by the attach button, voice clips, and a desktop file drop.
  Future<void> _uploadAndSend(
    List<int> bytes, {
    required String fileName,
    String? mimeOverride,
  }) async {
    _followNewest = true;
    final result = await _vm.sendAttachmentBytes(
      bytes,
      threadId: _vm.isMatrix ? _currentThreadId : '',
      fileName: fileName,
      confirm: sendConfirmation(context),
      l10n: context.l10n,
      mimeOverride: mimeOverride,
    );
    if (!mounted) return;
    final error = result.error;
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.uploadFailed(error))));
    } else if (result.failureReason != null) {
      _showNotSent(result.failureReason!);
    }
    // The row is inserted before this returns; the provider listener animates
    // once it is laid out. Only a send that left no row must drop the flag.
    if (!result.queued && !result.sent) _followNewest = false;
  }

  /// Files dragged onto the chat. Confirmed before anything is uploaded,
  /// the same way FluffyChat opens a send dialog on drop.
  Future<void> _onFilesDropped(DropDoneDetails details) async {
    setState(() => _draggingFile = false);
    await _confirmFiles(details.files);
  }

  Future<void> _confirmFiles(List<XFile> files) async {
    final owner = _vm;
    if (files.isEmpty || _ui.sending) return;
    if (!await _vm.isUploadAvailable()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.httpUploadUnavailable)),
      );
      return;
    }
    if (!mounted) return;
    final send = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.sendDroppedFiles),
        content: SizedBox(
          width: 360,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final file in files)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.insert_drive_file_outlined),
                  title: Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.sendFiles),
          ),
        ],
      ),
    );
    if (send != true || !mounted) return;
    for (final file in files) {
      if (!mounted || _ui.sending) return;
      final Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (e) {
        if (mounted) _showNotice(context.l10n.uploadFailed(e.toString()));
        continue;
      }
      if (!mounted || bytes.isEmpty) continue;
      final name = file.name.trim().isEmpty ? 'file' : file.name;
      if (owner != _vm) return;
      await _prepareAndSend(bytes, name);
    }
  }

  /// Upload a hold-to-talk clip (Telegram MediaController → sendMessage).
  Future<void> _sendVoice(VoiceClip clip) async {
    if (_ui.sending) return;
    if (!await _vm.isUploadAvailable()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.httpUploadUnavailable)),
      );
      return;
    }
    if (!mounted) return;
    await ref.read(voicePlaybackControllerProvider).close();
    if (!mounted || !await previewVoice(context, widget.chatJid, clip)) return;
    if (!mounted) return;
    await _uploadAndSend(
      clip.bytes,
      fileName: clip.fileName,
      mimeOverride: clip.mime,
    );
  }

  /// Conversations `highlightInConference`: tap an occupant avatar to address them.
  void _mentionOccupant(String nick) {
    if (nick.trim().isEmpty || _selectionMode || _editingId != null) return;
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

  /// Long-press on a group bubble avatar → same member sheet as room profile.
  ///
  /// Uses the *live* roster entry (Gajim). A historical message does not keep
  /// kick/voice available after the sender goes offline; affiliation actions
  /// still need a real JID on that live entry (or an offline affiliate stub).
  Future<void> _onOccupantAvatarLongPress(String nick) async {
    if (nick.trim().isEmpty || _selectionMode) return;
    final room = _ui.room;
    if (room == null) return;
    final nav = await room.memberActions(context, ref, nick);
    if (!mounted || nav == null) return;
    final jid = nav.directChatId;
    if (jid != null && jid.isNotEmpty) {
      final accountId = _chatRef.accountId;
      openChat(context, ChatRef(accountId: accountId, conversationId: jid).key);
      return;
    }
    final mucPm = nav.privateRecipient;
    if (mucPm != null && mucPm.isNotEmpty) {
      _vm.setMucPmNick(mucPm);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  bool get _threadsEnabled =>
      _vm.isMatrix || (_vm.xmpp != null && ref.read(showThreadFeatureProvider));

  /// Quote sources are independent of thread membership.
  List<ChatMessage> _visibleMessages(List<ChatMessage> list) {
    if (!_lockThread || _currentThreadId.isEmpty) return list;
    final matrix = _vm.matrixTimeline;
    if (matrix != null) return matrix.threadMessages(_currentThreadId, list);
    return _vm.xmpp?.threadMessages(_currentThreadId, list) ?? list;
  }

  void _setThread(String? id, {String parent = '', bool userSelected = true}) {
    setState(() {
      _currentThreadId = id?.trim() ?? '';
      _currentThreadParent = parent;
      _userSelectedThread = userSelected;
    });
  }

  void _newThread({bool toast = true}) {
    if (_vm.isMatrix || !_threadsEnabled) return;
    final id = _vm.xmpp!.newThread();
    setState(() {
      _lockThread = false;
      _currentThreadId = id;
      _currentThreadParent = '';
      _userSelectedThread = true;
    });
    if (toast && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.switchedToNewThread)));
    }
  }

  void _clearThread({bool toast = true}) {
    setState(() {
      if (_vm.isMatrix) _replyingTo = null;
      _lockThread = false;
      _currentThreadId = '';
      _currentThreadParent = '';
      _userSelectedThread = true;
    });
    if (toast && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.clearedThread)));
    }
  }

  void _lockToThread(String threadId) {
    if (threadId.isEmpty) return;
    unawaited(_vm.matrixTimeline?.loadThread(threadId));
    setState(() {
      if (_vm.isMatrix) _replyingTo = null;
      _currentThreadId = threadId;
      _userSelectedThread = true;
      _lockThread = true;
    });
  }

  void _unlockThread() {
    if (!_lockThread) return;
    if (_vm.isMatrix) return _clearThread(toast: false);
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
      _setThread(null, userSelected: false);
      return;
    }
    final last = list.last;
    if (_ui.isGroup) {
      final follow = ref.read(followThreadInChannelProvider);
      // Incoming rows: only auto-follow when the pref is on.
      if (last.incoming && !follow) return;
    }
    _setThread(
      last.threadId.isEmpty ? null : last.threadId,
      parent: last.threadParent,
      userSelected: false,
    );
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

  Future<void> _send() async {
    if (_ui.sending) return;
    final raw = _input.text;
    if (raw.trim().isEmpty) return;

    // Take the composer's contents now, synchronously: the row is written to
    // the DB before any network work, and a second tap must find an empty
    // composer rather than queueing the same line twice.
    final reply = _replyingTo;
    if (reply != null) setState(() => _replyingTo = null);
    _input.clear();

    final body = await _prepareBodyForSend(raw);
    if (!mounted) return;
    if (body == null) {
      // Cancelled at the tracking prompt — put the draft back.
      _restoreUnsentDraft(raw, reply);
      return;
    }

    // The bubble goes up as soon as the row is written; the send itself only
    // reports back later (a failure notice, or nothing when it worked).
    // Watch for the row instead of scrolling now: `sendText` resolves the track
    // first, so the bubble does not exist yet at the next frame.
    _followNewest = true;
    final threadOn = _threadsEnabled && _currentThreadId.isNotEmpty;
    final result = await _vm.sendText(
      body,
      draft: raw,
      confirm: sendConfirmation(context),
      l10n: context.l10n,
      reply: reply,
      threadId: threadOn ? _currentThreadId : '',
      threadParent: threadOn ? _currentThreadParent : '',
    );
    if (!mounted) return;
    final failure = result.failureReason;
    if (failure != null) _showNotSent(failure);

    // A socket failure keeps the bubble with STATUS_SEND_FAILED and does not
    // restore the text. Only a send the user cancelled at a track dialog left
    // no row behind, and that draft must come back.
    if (!result.queued && !result.sent) {
      _followNewest = false;
      _restoreUnsentDraft(raw, reply);
      if (failure == null) _showUnsentNotice();
    }
  }

  /// Pre-send image metadata check (same preference / choices as URL untrack).
  ///
  /// Returns bytes to upload, or null if the user cancelled.
  Future<Uint8List?> _prepareMedia(Uint8List raw) async {
    if (!await loadRemoveTrackingEnabled() || !mounted) {
      return mounted ? raw : null;
    }
    final image = imageHasRemovableMetadata(raw);
    Uint8List? cleaned;
    try {
      cleaned = image ? stripImageMetadata(raw) : stripMediaTags(raw);
      if (cleaned == null) return raw;
      if (image && imageHasRemovableMetadata(cleaned)) cleaned = null;
    } on FormatException {
      cleaned = null;
    }
    final l10n = context.l10n;
    if (cleaned == null) {
      final sendOriginal = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.trackingWarning),
          content: Text(
            image ? l10n.trackingExifStripFailed : l10n.metadataFailed,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.trackingSendOriginal),
            ),
          ],
        ),
      );
      return sendOriginal == true ? raw : null;
    }

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.trackingWarning),
        content: Text(image ? l10n.trackingExifDetected : l10n.metadataFound),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'original'),
            child: Text(l10n.trackingSendOriginal),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cleaned'),
            child: Text(l10n.trackingSendSafely),
          ),
        ],
      ),
    );
    return switch (choice) {
      'original' => raw,
      'cleaned' => cleaned,
      _ => null,
    };
  }

  /// Pre-send tracking check. Returns body to send, or null if cancelled.
  Future<String?> _prepareBodyForSend(String raw) async {
    final enabled = await loadRemoveTrackingEnabled();
    if (!mounted) return null;
    if (!enabled) return raw;

    final untracker = Untracker(raw);
    if (!untracker.inspect()) return raw;

    final l10n = context.l10n;
    var canceled = false;
    BuildContext? checkingCtx;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          checkingCtx = ctx;
          return AlertDialog(
            content: Text(l10n.trackingChecking),
            actions: [
              TextButton(
                onPressed: () {
                  canceled = true;
                  Navigator.of(ctx).pop();
                },
                child: Text(l10n.cancel),
              ),
            ],
          );
        },
      ),
    );

    UntrackResult? cleaned;
    Object? error;
    try {
      cleaned = await untracker.untrack();
    } catch (e) {
      error = e;
    }
    if (!mounted) return null;
    final open = checkingCtx;
    if (open != null && open.mounted) Navigator.of(open).pop();
    if (canceled) return null;

    if (error != null) {
      // Tracking was detected (inspect) but network failed — still warn.
      final sendOriginal = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.trackingWarning),
          content: Text(l10n.trackingNetworkError),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.trackingSendOriginal),
            ),
          ],
        ),
      );
      return sendOriginal == true ? raw : null;
    }

    final text = cleaned!.text;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.trackingWarning),
        content: Text(l10n.trackingWarningDetected(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'original'),
            child: Text(l10n.trackingSendOriginal),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cleaned'),
            child: Text(l10n.trackingSendSafely),
          ),
        ],
      ),
    );
    return switch (choice) {
      'original' => raw,
      'cleaned' => text,
      _ => null,
    };
  }

  /// Loads the saved front row. Ignored if the user already picked an emoji
  /// while the read was in flight: that newer choice must not be overwritten
  /// by the one from disk.
  Future<void> _restoreQuickReactions() async {
    final loaded = await loadQuickReactions();
    if (!mounted || !identical(_quickReactions, kQuickReactions)) return;
    setState(() => _quickReactions = loaded);
  }

  /// Adds or withdraws [emoji] on the message addressed by [targetId].
  Future<void> _toggleReaction(String targetId, String emoji) async {
    final ok = await _vm.toggleReaction(targetId, emoji);
    if (ok || !mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.reactionSendFailed)));
  }

  Future<void> _showPinned() async {
    if (!mounted) return;
    final ids = await ref.read(pinnedIdsProvider(widget.chatJid).future);
    final bodies = await _vm.pinnedBodies(ids);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          PinnedSheet(chatJid: widget.chatJid, pinnedIds: ids, bodies: bodies),
    );
  }

  void _startReply(ChatMessage message, String body) {
    _adoptThreadForReply(message);
    setState(() {
      _replyingTo = (
        id: message.eventId,
        body: body,
        author: message.incoming ? _peerJid : 'You',
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  Future<void> _openChatProfile() => openConversationProfile(
    context,
    chatJid: widget.chatJid,
    embedded: widget.embedded,
    focus: _focus,
    ui: _ui,
    xmpp: _vm.xmpp,
  );

  /// Long-press on a message: the context menu, then whatever it leads to.
  Future<void> _showMessageMenu(
    ChatMessage message,
    String body,
    Rect anchor,
  ) async {
    if (!mounted) return;
    // Before the pinned await, so another long-press never leaves a stale menu.
    dismissActiveMessageMenu();
    if (!message.incoming &&
        message.sendStatus == MessageSendStatus.sendFailed) {
      final l = context.l10n;
      final action = await failedMessageActions(context, message);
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
        edited = await _prepareBodyForSend(text);
        if (edited == null || !mounted) return;
      }
      try {
        final ok = await _vm.retry(
          message,
          sendConfirmation(context),
          l,
          edited: edited,
        );
        if (!ok && mounted) _showNotSent(l.messageNotDeliveredTitle);
      } catch (_) {
        if (mounted) _showNotSent(l.notConnectedTryAgain);
      }
      return;
    }
    final pinned = await _vm.isPinned(message.eventId);
    if (!mounted) return;

    final isFileMessage =
        message.mediaUrl.isNotEmpty || message.localPath.isNotEmpty;
    final decrypted = !message.security.decryptionFailed && !message.retracted;
    final offerTranslate = canOfferTranslate(
      body: body,
      decrypted: decrypted,
      retracted: message.retracted,
      hasMedia: isFileMessage,
    );
    final actions = MessageActions.for_(
      mine: !message.incoming,
      moderate:
          _ui.canModerate && message.incoming && message.serverId.isNotEmpty,
      groupchat: _ui.isGroup,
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
          !_vm.isMatrix ||
          (!message.isPoll &&
              !isFileMessage &&
              message.eventId.startsWith(r'$')),
      pinned: pinned,
      canSaveFile:
          !kIsWeb && isFileMessage && mediaStore.existsSync(message.localPath),
      canSaveSticker: _canSaveSticker(message),
      canCopySelection: !isFileMessage && body.trim().isNotEmpty && decrypted,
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

    if (actions.canCopySelection) {
      _selectedSlice = body;
      setState(() => _selectingMessageId = message.id);
    }
    final picked = await showMessageMenu(
      context,
      actions: actions,
      trackIsPlaintext: message.security.plaintext,
      anchor: anchor,
      quickReactions: _quickReactions,
    );
    final slice = _selectedSlice;
    if (mounted && _selectingMessageId != null) {
      setState(() => _selectingMessageId = null);
    }
    if (!mounted || picked == null) return;

    if (picked is MessageMenuReaction) {
      // An emoji from the full palette joins the front row, so reopening the
      // menu shows it without opening the palette again. Picks from the front
      // row are already there and keep their order.
      if (picked.fromMore) {
        final updated = promoteQuickReaction(_quickReactions, picked.emoji);
        setState(() => _quickReactions = updated);
        unawaited(saveQuickReactions(updated));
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
        _adoptThreadForReply(message);
        setState(() {
          _replyingTo = (
            id: message.eventId,
            body: body,
            author: message.incoming
                ? (_ui.isGroup
                      ? _ui.room?.memberIdentity(message.sender)?.name ??
                            message.sender
                      : _peerJid)
                : context.l10n.you,
          );
        });
        // The keyboard is what the user wants next; opening the composer
        // without it leaves them typing at nothing.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _focus.requestFocus(),
        );
      case MessageAction.onlyThisThread:
        _lockToThread(
          message.threadId.isEmpty ? message.eventId : message.threadId,
        );
      case MessageAction.copy:
        unawaited(_copyToClipboard(body));
      case MessageAction.copySelection:
        if (slice.isEmpty) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(context.l10n.nothingToCopy)));
          break;
        }
        unawaited(_copyToClipboard(slice));
      case MessageAction.translate:
        unawaited(_translateMessage(message, body));
      case MessageAction.select:
        _toggleSelected(message);
      case MessageAction.report:
        await reportMatrixEvent(context, _vm.matrix!, message);
      case MessageAction.forward:
        if (_vm.matrix case final actions?) {
          await forwardMatrixMessages(context, actions, [message]);
        } else {
          await _forwardMessage(message, body);
        }
      case MessageAction.saveFile:
        await _saveMessageFile(message);
      case MessageAction.saveSticker:
        await _saveMessageSticker(message);
      case MessageAction.pin:
        await _vm.togglePinned(message.eventId);
        if (mounted) setState(() {});
      case MessageAction.edit:
        setState(() {
          _editingId = message.eventId;
          _editingBody = body;
        });
      case MessageAction.retract:
        if (!await _confirmRetract()) return;
        await _doRetract(message);
    }
  }

  /// Fetches a translation and shows it under the bubble for this open chat.
  Future<void> _translateMessage(ChatMessage message, String body) async {
    final l10n = context.l10n;
    final cacheKey = message.eventId.isNotEmpty
        ? message.eventId
        : 'body:${body.hashCode}';
    if (_translations.containsKey(cacheKey)) {
      if (mounted) setState(() {});
      return;
    }
    final prefs = await TranslationPrefs.load();
    if (!mounted) return;
    if (!translationService.isConfigured(prefs)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.translationNotConfigured)));
      return;
    }
    setState(() => _translating.add(cacheKey));
    try {
      final lang = Localizations.localeOf(context).languageCode;
      final result = await translationService.translateOnce(
        body,
        prefs: prefs,
        uiLanguageCode: lang,
      );
      if (!mounted) return;
      final engineLabel = switch (prefs.engine) {
        TranslationEngineId.libreTranslate => l10n.translationLibreTranslate,
        TranslationEngineId.deepL => l10n.translationDeepL,
        TranslationEngineId.offlineTranslator =>
          l10n.translationOfflineTranslator,
      };
      setState(() {
        _translations[cacheKey] = BubbleTranslation(
          text: result.text,
          engine: engineLabel,
          source: l10n.translationSourceLocal,
        );
        _translating.remove(cacheKey);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _translating.remove(cacheKey));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.translationFailed('$e'))));
    }
  }

  Future<void> _copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
  }

  /// Copies a downloaded attachment out of the private media store.
  Future<void> _saveMessageFile(ChatMessage message) async {
    final l10n = context.l10n;
    final name = message.mediaName.isNotEmpty
        ? message.mediaName
        : (message.mediaUrl.isNotEmpty ? l10n.fileAttachment : 'file');
    final messenger = ScaffoldMessenger.of(context);
    try {
      final dest = await mediaStore.copyToPublic(
        message.localPath,
        mime: message.mediaMime,
        preferredName: name,
      );
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(l10n.savedToPath(dest))));
    } on SaveCancelled {
      return;
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.couldNotSaveFile('$e'))),
      );
    }
  }

  /// Retracts [message]; the view model applies it locally only after the
  /// send succeeded.
  Future<void> _doRetract(ChatMessage message) async {
    final sent = await _vm.retractMessage(message.eventId);
    if (!mounted) return;
    if (!sent) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.couldNotRetractUnsent)),
      );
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.cannotForwardEncrypted)),
      );
      return;
    }
    final items = [(message: message, body: wire)];
    await _pickTargetAndForwardStanza(items, selectionCount: 1);
  }

  /// Sends a correction for [_editingId] and stores it.
  Future<void> _submitCorrection(String body) async {
    final targetId = _editingId;
    if (targetId == null) return;
    final failure = await _vm.submitCorrection(
      targetId,
      body,
      l10n: context.l10n,
    );
    if (!mounted) return;
    if (failure != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.notCorrected(failure))),
      );
      return;
    }
    setState(() {
      _editingId = null;
      _editingBody = '';
    });
  }

  /// Telegram caps multi-select at 100 (`ChatActivity` selection).
  static const _maxSelection = 100;

  /// Adds or removes [message] from the selection.
  ///
  /// A message with no addressable id cannot be forwarded or retracted, so it
  /// is not selectable at all — offering it would produce a selection the user
  /// cannot act on.
  void _toggleSelected(ChatMessage message) {
    if (message.eventId.isEmpty || message.retracted) return;
    final removing = _selection.contains(message.eventId);
    if (!removing && _selection.length >= _maxSelection) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.selectionLimitReached(_maxSelection)),
        ),
      );
      return;
    }
    setState(() {
      // Entering selection dismisses the reply / edit chrome.
      if (_selection.isEmpty) {
        _replyingTo = null;
        _editingId = null;
        _editingBody = '';
      }
      if (removing) {
        _selection.remove(message.eventId);
      } else {
        _selection.add(message.eventId);
      }
    });
  }

  void _clearSelection() => setState(_selection.clear);

  /// Copy selected messages as a quoted transcript.
  Future<void> _copySelection() async {
    if (_selection.isEmpty) return;
    final text = formatQuotedTranscript(
      _transcriptItemsForIds(_selection.toList()),
    );
    if (text.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.nothingToCopy)));
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
    _clearSelection();
  }

  Future<void> _forwardSelection() async {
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.nothingToForward)));
      return;
    }
    final canMerge =
        messages.length > 1 &&
        (matrix == null || messages.every((m) => m.mediaUrl.isEmpty));
    final merge = canMerge ? await _pickForwardMode() : false;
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
  Future<bool?> _pickForwardMode() {
    final l10n = context.l10n;
    return showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.merge_type),
              title: Text(l10n.forwardMerged),
              subtitle: Text(l10n.forwardMergedSummary),
              onTap: () => Navigator.pop(ctx, true),
            ),
            ListTile(
              leading: const Icon(Icons.view_agenda_outlined),
              title: Text(l10n.forwardSeparately),
              subtitle: Text(l10n.forwardSeparatelySummary),
              onTap: () => Navigator.pop(ctx, false),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// Optional comment for XEP-0297 outer message. Null = cancelled.
  Future<String?> _askForwardComment() async {
    final l10n = context.l10n;
    final controller = TextEditingController();
    final comment = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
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
            child: Text(l10n.sendFiles),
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
    final target = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ForwardTargetSheet(
        selectionCount: selectionCount,
        subtitle: context.l10n.forwardSubtitle,
      ),
    );
    if (target == null || !mounted) return false;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final result = await _vm.xmpp!.forwardToChat(
      items: items,
      targetKey: target,
    );
    final destPeer = result.destPeer;
    if (result.blocked) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.unblockBeforeForward(destPeer))),
      );
      return false;
    }
    final outcome = result.outcome;
    if (outcome == null) return false;
    if (!outcome.ok) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            l10n.forwardedPartialThenStopped(
              outcome.forwarded,
              items.length,
              destPeer,
            ),
          ),
        ),
      );
      return false;
    }
    messenger.showSnackBar(SnackBar(content: Text(l10n.forwardedTo(destPeer))));
    return true;
  }

  /// Long-press XEP-0297: target picker, optional comment, then send.
  Future<bool> _pickTargetAndForwardStanza(
    List<({ChatMessage message, String body})> items, {
    required int selectionCount,
  }) async {
    if (!mounted || items.isEmpty) return false;
    final target = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ForwardTargetSheet(
        selectionCount: selectionCount,
        subtitle: context.l10n.forwardStanzaSubtitle,
      ),
    );
    if (target == null || !mounted) return false;
    final comment = await _askForwardComment();
    if (comment == null || !mounted) return false;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final result = await _vm.xmpp!.forwardStanzaToChat(
      items: items,
      targetKey: target,
      comment: comment,
    );
    final destPeer = result.destPeer;
    if (result.blocked) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.unblockBeforeForward(destPeer))),
      );
      return false;
    }
    final outcome = result.outcome;
    if (outcome == null) return false;
    if (!outcome.ok) {
      final text = result.refusedEncrypted
          ? l10n.cannotForwardEncrypted
          : l10n.forwardedPartialThenStopped(
              outcome.forwarded,
              items.length,
              destPeer,
            );
      messenger.showSnackBar(SnackBar(content: Text(text)));
      return false;
    }
    messenger.showSnackBar(SnackBar(content: Text(l10n.forwardedTo(destPeer))));
    return true;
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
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
    final messenger = ScaffoldMessenger.of(context);
    final result = await _vm.deleteMineByIds(List<String>.from(_selection));
    if (!mounted) return;
    final l10n = context.l10n;
    if (result.mine == 0) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.onlyOwnMessagesRetractable)),
      );
      return;
    }
    if (result.deleted < result.mine) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.retractedPartial(result.deleted, result.mine)),
        ),
      );
    }
    _clearSelection();
  }

  void _showUnsentNotice() {
    _showNotice(context.l10n.messageNotSentSnack);
  }

  /// Puts a draft back after a send that never reached the DB.
  ///
  /// The composer is emptied up front (so the bubble can appear at once), so
  /// anything that stops the send before the row is written has to undo that —
  /// text and the reply-quote it was going to carry.
  void _restoreUnsentDraft(
    String text,
    ({String id, String body, String author})? reply,
  ) {
    if (!mounted) return;
    setState(() {
      if (_input.text.isNotEmpty) return;
      _input.text = text;
      if (reply != null && _replyingTo == null) _replyingTo = reply;
    });
  }

  Future<void> _loadHistory() async {
    final count = await _vm.timeline.loadHistory();
    if (!mounted) return;
    final l10n = context.l10n;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          count == null
              ? l10n.couldNotLoadHistory
              : l10n.loadedArchivedMessages(count),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    _syncVisibility();
    final ui = ref.watch(chatViewModelProvider(widget.chatJid));
    final peerTyping =
        ref.watch(contactTypingProvider(widget.chatJid)).value ??
        TypingState.inactive;
    final presence = ui.isGroup
        ? null
        : ref.watch(contactPresenceProvider(widget.chatJid)).value;
    final messages = ref.watch(messagesProvider(widget.chatJid));
    final history = _showCallHistory
        ? ref.watch(callHistoryProvider(widget.chatJid)).valueOrNull
        : null;
    _renderedLatest = messages.valueOrNull?.lastOrNull;
    final threadsOn =
        _vm.isMatrix ||
        (_vm.xmpp != null && ref.watch(showThreadFeatureProvider));
    // Turning the pref on mid-chat must seed a composer thread, or the user
    // never gets a + to tap.
    ref.listen(showThreadFeatureProvider, (previous, next) {
      if (next && previous != true) {
        _userSelectedThread = false;
        _updateThreadFromLastMessage();
      }
    });
    // Follow a row that appears after a send. Doing this from the provider
    // rather than a one-shot post-frame callback is what makes the glide start
    // *after* the bubble is laid out: the row is written only once the track
    // has resolved, which can be several frames after the send starts.
    ref.listen(messagesProvider(widget.chatJid), (previous, next) {
      final before = previous?.value;
      final after = next.value;
      if (before == null ||
          after == null ||
          before.isEmpty ||
          after.isEmpty ||
          after.last.id == before.last.id) {
        return;
      }
      if (!_followNewest && !_atBottom) return;
      _followNewest = false;
      _followToBottom();
    });
    // The chosen track, not the negotiated one. The header says what the user
    // picked; whether it can actually be used is decided at send time and
    // explained there if not.
    final track = ref.watch(
      conversationEncryptionProvider((
        widget.chatJid,
        !ui.isGroup || ui.mucEncryptable,
      )),
    );
    final appearance =
        ref.watch(chatAppearanceProvider(widget.chatJid)).value ??
        const ChatAppearance();
    final backgroundEpoch = ref.watch(chatRowRevisionProvider);
    final attachEnabled =
        ref.watch(uploadAvailableProvider(widget.chatJid)).value ?? false;
    final chatRow = ref.watch(conversationProvider(widget.chatJid));
    final title = chatRow?.conversationName ?? _peerJid;
    final compact =
        MediaQuery.sizeOf(context).width < (widget.embedded ? 900 : 480);
    final tools = [
      (Icons.search, l10n.searchInChat, () => _openInChatSearch()),
      if (_vm.isMatrix)
        (
          Icons.poll_outlined,
          l10n.pollList,
          () => openPolls(context, widget.chatJid),
        ),
      (
        Icons.calendar_month,
        l10n.searchCalendar,
        () => _openInChatSearch(calendar: true),
      ),
      (Icons.push_pin_outlined, l10n.pinnedMessages, _showPinned),
      (Icons.more_vert, l10n.details, _openChatProfile),
    ];
    // Telegram ChatAction mode: back clears selection. Monocles: back also
    // leaves "only this thread" before leaving the chat.
    return PopScope(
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
            appBar: AppBar(
              // Embedded panes are rounded cards now; a title flush with the
              // card's corner clipped the 40 dp avatar at the top-left arc.
              // The mobile route keeps its edge-to-edge title.
              titleSpacing: _selectionMode ? null : (widget.embedded ? 12 : 0),
              automaticallyImplyLeading: !widget.embedded && !_selectionMode,
              leading: _selectionMode
                  ? IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: l10n.cancel,
                      onPressed: _clearSelection,
                    )
                  : null,
              // Telegram createActionMode: count title + bulk actions.
              title: _selectionMode
                  ? Text(l10n.selectedCount(_selection.length))
                  : Row(
                      children: [
                        ContactAvatar(
                          jid: _peerJid,
                          chatKey: widget.chatJid,
                          title: title,
                          radius: AppDimens.avatarChat / 2,
                          hero: true,
                          showPresence: !ui.isGroup,
                          presence: presence?.show,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                ui.isGroup
                                    ? (peerTyping == TypingState.composing
                                          ? l10n.typingIndicator
                                          : ui.room?.subtitle(l10n) ??
                                                l10n.joining)
                                    : _peerStatusSubtitle(
                                        context,
                                        title,
                                        peerTyping,
                                        status: contactStatus(
                                          l10n,
                                          presence,
                                          fallback: _vm.isMatrix
                                              ? ui.room?.subtitle(l10n)
                                              : null,
                                        ),
                                      ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppDimens.timeFontSize,
                                  fontWeight: FontWeight.w400,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                  fontStyle: peerTyping != TypingState.inactive
                                      ? FontStyle.italic
                                      : FontStyle.normal,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
              actions: _selectionMode
                  ? [
                      IconButton(
                        icon: const Icon(Icons.copy),
                        tooltip: l10n.copyText,
                        onPressed: _copySelection,
                      ),
                      IconButton(
                        icon: const Icon(Icons.forward),
                        tooltip: l10n.forward,
                        onPressed: _forwardSelection,
                      ),
                      IconButton(
                        icon: const Icon(Icons.undo),
                        tooltip: l10n.retractMine,
                        onPressed: _deleteSelection,
                      ),
                    ]
                  : [
                      if (!ui.isGroup || _vm.xmpp == null)
                        CallButton(_chatRef, group: ui.isGroup),
                      if (_vm.xmpp == null || !ui.isGroup || ui.mucEncryptable)
                        EncBadge(
                          compact: compact,
                          label: track?.label ?? '',
                          locked: track?.enabled ?? false,
                          onTap: _vm.xmpp == null
                              ? _openChatProfile
                              : () => showTrackPicker(
                                  context,
                                  ref,
                                  widget.chatJid,
                                ),
                        ),
                      if (compact)
                        PopupMenuButton<VoidCallback>(
                          icon: const Icon(Icons.more_vert),
                          onSelected: (action) => action(),
                          itemBuilder: (context) => [
                            for (final (icon, label, run) in tools)
                              PopupMenuItem(
                                value: run,
                                child: Row(
                                  children: [
                                    Icon(
                                      icon == Icons.more_vert
                                          ? Icons.info_outline
                                          : icon,
                                    ),
                                    const SizedBox(width: 12),
                                    Flexible(child: Text(label)),
                                  ],
                                ),
                              ),
                          ],
                        )
                      else
                        for (final (icon, label, run) in tools)
                          IconButton(
                            icon: Icon(icon),
                            tooltip: label,
                            onPressed: run,
                          ),
                    ],
            ),
            body: DropTarget(
              onDragEntered: (_) {
                if (_draggingFile) return;
                setState(() => _draggingFile = true);
              },
              onDragExited: (_) {
                if (!_draggingFile) return;
                setState(() => _draggingFile = false);
              },
              onDragDone: (details) => unawaited(_onFilesDropped(details)),
              child: BackdropGroup(
                // One blurred snapshot of the transcript, shared by the composer
                // island (see `GlassPanel`).
                child: Stack(
                  children: [
                    ChatWallpaper(
                      chatJid: _peerJid,
                      appearance: appearance,
                      base: tg.pageBackground,
                      // Theme accent tints the pattern (per-chat colour was
                      // removed; the app theme colour already covers that).
                      accent: tg.accent,
                      imageEpoch: backgroundEpoch,
                      child: const SizedBox.expand(),
                    ),
                    Positioned.fill(
                      child: Column(
                        children: [
                          OutboxBanner(
                            chatKey: widget.chatJid,
                            onRetry: () => _vm.outbox.drain(
                              only: _peerJid,
                              confirm: sendConfirmation(context),
                            ),
                          ),
                          if (_vm.isMatrix && ui.isGroup)
                            CallButton.groupBanner(_chatRef),
                          // Rooms are not roster contacts — no subscription banner.
                          if (_vm.xmpp != null && !ui.isGroup)
                            ChatSubscriptionBanner(chatJid: widget.chatJid),
                          if (!ui.isGroup)
                            ChatPinnedStatusBanner(
                              chatJid: widget.chatJid,
                              onTap: () => unawaited(_openChatProfile()),
                            ),
                          if (ui.advice != null)
                            TrackAdviceBanner(
                              advice: ui.advice!,
                              onSwitch: _vm.xmpp!.adoptAdvice,
                              onDismiss: _vm.xmpp!.dismissAdvice,
                            ),
                          Expanded(
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                messages.when(
                                  data: (list) {
                                    final visible = _visibleMessages(list);
                                    if (visible.isEmpty &&
                                        (history == null || history.isEmpty)) {
                                      final focus = _activeFocusAnchor;
                                      if (!_didInitialScroll && focus != null) {
                                        _didInitialScroll = true;
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) {
                                              if (mounted) {
                                                unawaited(_missingFocus(focus));
                                              }
                                            });
                                      }
                                      return Center(
                                        child: Text(context.l10n.noMessagesYet),
                                      );
                                    }
                                    if (!_didInitialScroll &&
                                        !_initialScrollScheduled) {
                                      _ensureInitialScroll();
                                    } else if (_didInitialScroll &&
                                        !_lockThread &&
                                        _routeVisible) {
                                      _scheduleReadCheck();
                                    }
                                    return NotificationListener<
                                      ScrollNotification
                                    >(
                                      onNotification: _onScrollNotification,
                                      child: ChatMessageList(
                                        chatKey: widget.chatJid,
                                        history: history ?? const [],
                                        messages: visible,
                                        quickReaction: _quickReactions.first,
                                        onSwipeReply: _startReply,
                                        quoteSources: _lockThread ? list : null,
                                        showThreadFeature: threadsOn,
                                        scroll: _scroll,
                                        onRetryDecrypt: () => _loadHistory(),
                                        onReact: _toggleReaction,
                                        onMenu: _showMessageMenu,
                                        onToggleSelected: _toggleSelected,
                                        selectingMessageId: _selectingMessageId,
                                        onTextSelectionChanged: (slice) {
                                          _selectedSlice = slice;
                                        },
                                        onMentionNick: _mentionOccupant,
                                        onOccupantAvatarLongPress: (nick) =>
                                            unawaited(
                                              _onOccupantAvatarLongPress(nick),
                                            ),
                                        selectionMode: _selectionMode,
                                        selectedIds: _selection,
                                        translations: _translations,
                                        incomingTranslations:
                                            _stanzaTranslations(context),
                                        outgoingOriginals: _outgoingOriginals(),
                                        translatingIds: _translating,
                                        readAt: chatRow?.lastReadAt,
                                        unreadCount: _unreadCountHere ?? 0,
                                        unreadDividerKey: _unreadDividerKey,
                                        focusMessageAnchor: _activeFocusAnchor,
                                        focusMessageKey: _focusMessageKey,
                                        highlightMessageAnchor:
                                            _replyHighlightAnchor,
                                        onReplyTap: _jumpToReply,
                                        onForwardTap: (jid, roomStanzaId) =>
                                            unawaited(
                                              _openForwardOrigin(
                                                jid,
                                                roomStanzaId: roomStanzaId,
                                              ),
                                            ),
                                        bubbleStyle: appearance.bubble,
                                        isGroup: ui.isGroup,
                                        groupReads:
                                            ui.isGroup &&
                                            (_vm.isMatrix || ui.mucEncryptable),
                                        room: ui.room,
                                        highlightNicks: highlightNicksFor(
                                          mucNick: ui.mucNick,
                                          chatKey: widget.chatJid,
                                        ),
                                        peerName: title,
                                        selfNick: ui.mucNick,
                                        loadingOlder: _loadingOlder,
                                      ),
                                    );
                                  },
                                  loading: () => const Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                  error: (e, _) => Center(child: Text('$e')),
                                ),
                                if (ui.isGroup &&
                                    (ui.room?.subject?.trim().isNotEmpty ??
                                        false))
                                  Positioned(
                                    top: 6,
                                    left: 10,
                                    right: 10,
                                    child: ChatTopicBanner(
                                      chatJid: widget.chatJid,
                                      subject: ui.room!.subject!.trim(),
                                    ),
                                  ),
                                // Inside the transcript, not the Scaffold's
                                // floatingActionButton: the composer is part of
                                // the body, so a scratch-level FAB lands on the
                                // input island and covers the send slot. Anchored
                                // here it always sits above whatever the composer
                                // is currently showing.
                                Positioned(
                                  right: 16,
                                  bottom: 12,
                                  child: AnimatedSwitcher(
                                    duration: motionDuration(
                                      context,
                                      kMotionFast,
                                    ),
                                    switchInCurve: kMotionEnter,
                                    switchOutCurve: kMotionExit,
                                    layoutBuilder: (current, previous) => Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        for (final child in previous)
                                          IgnorePointer(
                                            child: ExcludeSemantics(
                                              child: child,
                                            ),
                                          ),
                                        ?current,
                                      ],
                                    ),
                                    transitionBuilder: (child, animation) {
                                      return FadeTransition(
                                        opacity: animation,
                                        child: ScaleTransition(
                                          scale: Tween<double>(
                                            begin: 0.75,
                                            end: 1,
                                          ).animate(animation),
                                          child: child,
                                        ),
                                      );
                                    },
                                    child: !_selectionMode && !_atBottom
                                        ? _scrollButton(tg)
                                        : const SizedBox.shrink(
                                            key: ValueKey(
                                              'scroll-button-hidden',
                                            ),
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Editing replaces the input bar rather than sitting above it: two
                          // text fields in one chat is ambiguous about which one a keystroke
                          // goes to.
                          MotionCollapse(
                            visible: ui.mucPmNick != null,
                            child: Material(
                              color: tg.accent.withValues(alpha: 0.12),
                              child: ListTile(
                                dense: true,
                                leading: Icon(
                                  Icons.lock_outline,
                                  color: tg.accent,
                                  size: 20,
                                ),
                                title: Text(
                                  l10n.privateMessageTo(ui.mucPmNick ?? ''),
                                  style: TextStyle(
                                    color: tg.accent,
                                    fontSize: 13,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  tooltip: l10n.cancel,
                                  onPressed: () => _vm.setMucPmNick(null),
                                ),
                              ),
                            ),
                          ),
                          // Always visible when the feature is on so users can
                          // start a thread (tap) without hunting for a menu.
                          MotionCollapse(
                            visible:
                                threadsOn && (!_vm.isMatrix || _lockThread),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                              child: Row(
                                children: [
                                  GestureDetector(
                                    onTap: () {
                                      if (_lockThread) {
                                        _unlockThread();
                                      } else {
                                        _newThread();
                                      }
                                    },
                                    onLongPress: _clearThread,
                                    child: _currentThreadId.isEmpty
                                        ? Icon(
                                            Icons.add_box_outlined,
                                            size: 22,
                                            color: tg.accent,
                                          )
                                        : ThreadIdenticon(
                                            threadId: _currentThreadId,
                                            size: 22,
                                            locked: _lockThread,
                                          ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _lockThread
                                          ? l10n.onlyThisThread
                                          : (_currentThreadId.isEmpty
                                                ? l10n.tapToStartThread
                                                : l10n.longPressClearThread),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: tg.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const VoiceMiniPlayer(),
                          MotionCollapse(
                            visible: _replyingTo != null && _editingId == null,
                            child: ReplyPreview(
                              author: _replyingTo?.author ?? '',
                              body: _replyingTo?.body ?? '',
                              onCancel: () =>
                                  setState(() => _replyingTo = null),
                              onTap: () => _jumpToReply(_replyingTo!.id),
                            ),
                          ),
                          MotionCollapse(
                            visible: _notice != null,
                            child: _ChatNoticeBanner(
                              message: _notice?.message ?? '',
                              onDetails: _notice?.onDetails,
                              onDismiss: _clearNotice,
                            ),
                          ),
                          // Selection actions live in the AppBar (Telegram action mode).
                          // The composer stays hidden so keystrokes cannot go to a draft
                          // while the user is picking messages.
                          AnimatedSwitcher(
                            duration: motionDuration(context, kMotionBase),
                            switchInCurve: kMotionEnter,
                            switchOutCurve: kMotionExit,
                            layoutBuilder: (current, previous) => Stack(
                              alignment: Alignment.bottomCenter,
                              children: [
                                // While two composers overlap, only the incoming
                                // one may take focus, taps, or semantics. The
                                // outgoing field otherwise keeps the soft
                                // keyboard up and lets a tap land on a control
                                // that is visibly fading away.
                                for (final child in previous)
                                  IgnorePointer(
                                    child: ExcludeFocus(
                                      child: ExcludeSemantics(child: child),
                                    ),
                                  ),
                                ?current,
                              ],
                            ),
                            transitionBuilder: (child, animation) {
                              return FadeTransition(
                                opacity: animation,
                                child: SizeTransition(
                                  sizeFactor: animation,
                                  axis: Axis.vertical,
                                  alignment: Alignment.bottomCenter,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, 0.06),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                              );
                            },
                            child: _selectionMode
                                ? const SizedBox.shrink(
                                    key: ValueKey('selection-composer'),
                                  )
                                : _editingId != null
                                ? EditComposer(
                                    key: const ValueKey('edit-composer'),
                                    initialText: _editingBody,
                                    onSubmit: _submitCorrection,
                                    onCancel: () => setState(() {
                                      _editingId = null;
                                      _editingBody = '';
                                    }),
                                  )
                                : ChatInputBar(
                                    key: const ValueKey('message-composer'),
                                    controller: _input,
                                    focusNode: _focus,
                                    onChanged: _vm.onInputChanged,
                                    onSend: _send,
                                    onAttach: () =>
                                        unawaited(_showAttachMenu()),
                                    onVoice: _sendVoice,
                                    onPaste: () => _paste(textFallback: true),
                                    onStickers: _toggleStickers,
                                    stickersOpen: _stickersOpen,
                                    attachEnabled: attachEnabled,
                                  ),
                          ),
                          MotionCollapse(
                            visible:
                                _stickersOpen &&
                                !_selectionMode &&
                                _editingId == null,
                            child: SizedBox(
                              height: 280,
                              child: StickerPanel(
                                stickers: _stickers ?? const Stream.empty(),
                                onInsert: _insertStickerText,
                                onSend: (sticker) =>
                                    unawaited(_sendSticker(sticker)),
                                onAdd: () => unawaited(_addStickerFromFile()),
                                onDelete: (sticker) =>
                                    unawaited(_vm.deleteSticker(sticker.id)),
                              ),
                            ),
                          ),
                        ],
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
          ),
          // Covers app bar, transcript, FAB, and input while the OS picker is up
          // so nothing behind it can be tapped or scrolled.
          if (ui.pickingFile)
            const ModalBarrier(dismissible: false, color: Color(0x66000000)),
        ],
      ),
    );
  }

  /// The scroll button, which is one of two things depending on whether there is
  /// anything unread.
  Widget _scrollButton(AppColors tg) {
    final l10n = context.l10n;
    final unread = _unreadCountHere ?? 0;
    final hasUnreadDivider =
        unread > 0 && _unreadDividerKey.currentContext != null;
    return FloatingActionButton.small(
      key: ValueKey(hasUnreadDivider ? 'scroll-to-unread' : 'scroll-to-latest'),
      // The switcher can keep two FABs mounted during a cross-fade. Two
      // default hero tags in one route make the next push assert (and pick the
      // wrong FAB in release), and this button never needs a hero flight.
      heroTag: null,
      backgroundColor: hasUnreadDivider ? tg.accent : tg.peerBubble,
      // White on the accent, and the accent on the pale bubble: both pairs are
      // legible, and the colour difference is what tells the two states apart
      // without reading the icon.
      foregroundColor: hasUnreadDivider ? Colors.white : tg.accent,
      tooltip: hasUnreadDivider ? l10n.jumpToFirstUnread : l10n.scrollToLatest,
      onPressed: hasUnreadDivider ? () => _jumpToUnread() : _followToBottom,
      child: Icon(
        hasUnreadDivider
            ? Icons.keyboard_double_arrow_up
            : Icons.keyboard_arrow_down,
      ),
    );
  }
}

/// Inline transient notice shown above the composer.
///
/// A fixed [SnackBar] is laid out by the [Scaffold] at the bottom of the body
/// and does not avoid the floating input island, so it covers the composer it
/// is warning about. This banner lives in the body column above the island, so
/// it can never hide the field, and is dismissed by hand or by its timer.
class _ChatNoticeBanner extends StatelessWidget {
  const _ChatNoticeBanner({
    required this.message,
    required this.onDismiss,
    this.onDetails,
  });

  final String message;
  final VoidCallback onDismiss;
  final VoidCallback? onDetails;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    return Material(
      color: tg.danger.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 18, color: tg.danger),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(fontSize: 13, color: tg.textPrimary),
              ),
            ),
            if (onDetails != null)
              TextButton(onPressed: onDetails, child: Text(l10n.details)),
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 18),
              tooltip: l10n.dismiss,
              color: tg.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Manual coordinate entry for a static `geo:` location message. Kept simple
/// and permission-free: no GPS plugin, works identically on desktop and web.
class _LocationInputDialog extends StatefulWidget {
  const _LocationInputDialog();

  @override
  State<_LocationInputDialog> createState() => _LocationInputDialogState();
}

class _LocationInputDialogState extends State<_LocationInputDialog> {
  final _lat = TextEditingController();
  final _lon = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  void _submit() {
    final lat = double.tryParse(_lat.text.trim().replaceAll(',', '.'));
    final lon = double.tryParse(_lon.text.trim().replaceAll(',', '.'));
    if (lat == null ||
        lon == null ||
        lat < -90 ||
        lat > 90 ||
        lon < -180 ||
        lon > 180) {
      setState(() => _error = context.l10n.locationInvalid);
      return;
    }
    Navigator.pop(context, GeoPoint(latitude: lat, longitude: lon, zoom: 15));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.shareLocationTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _lat,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: InputDecoration(
              labelText: l10n.latitude,
              hintText: '35.6762',
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _lon,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: InputDecoration(
              labelText: l10n.longitude,
              hintText: '139.6503',
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.sendFiles)),
      ],
    );
  }
}
