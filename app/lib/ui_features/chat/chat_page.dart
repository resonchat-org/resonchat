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
import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/location.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/platform/shared_files.dart';
import 'package:resonchat/platform/voice_recorder.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/translatable_text.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/external_input.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chat/appearance.dart';
import 'package:resonchat/ui_features/chat/chat_input_bar.dart';
import 'package:resonchat/ui_features/chat/chat_message_list.dart';
import 'package:resonchat/ui_features/chat/chat_nicks.dart';
import 'package:resonchat/ui_features/chat/chat_preferences.dart';
import 'package:resonchat/ui_features/chat/chat_scroll.dart';
import 'package:resonchat/ui_features/chat/chat_status_banner.dart';
import 'package:resonchat/ui_features/chat/chat_topic_banner.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/chat/chat_wallpaper.dart';
import 'package:resonchat/ui_features/chat/conference_mention.dart';
import 'package:resonchat/ui_features/chat/conversation_profile.dart';
import 'package:resonchat/ui_features/chat/desktop_chat.dart';
import 'package:resonchat/ui_features/chat/forward_target_sheet.dart';
import 'package:resonchat/ui_features/chat/matrix/event_context.dart';
import 'package:resonchat/ui_features/chat/matrix/message_actions.dart';
import 'package:resonchat/ui_features/chat/matrix/polls_page.dart';
import 'package:resonchat/ui_features/chat/media_attachment.dart';
import 'package:resonchat/ui_features/chat/media_viewer_page.dart';
import 'package:resonchat/ui_features/chat/message_actions.dart';
import 'package:resonchat/ui_features/chat/message_details.dart';
import 'package:resonchat/ui_features/chat/message_selection.dart';
import 'package:resonchat/ui_features/chat/message_sticker_actions.dart';
import 'package:resonchat/ui_features/chat/photo_editor.dart';
import 'package:resonchat/ui_features/chat/pinned_sheet.dart';
import 'package:resonchat/ui_features/chat/quoted_transcript.dart';
import 'package:resonchat/ui_features/chat/reaction_recents.dart';
import 'package:resonchat/ui_features/chat/sticker_album_dialogs.dart';
import 'package:resonchat/ui_features/chat/sticker_panel.dart';
import 'package:resonchat/ui_features/chat/thread_identicon.dart';
import 'package:resonchat/ui_features/chat/tracking_dialog.dart';
import 'package:resonchat/ui_features/chat/transcript_rows.dart';
import 'package:resonchat/ui_features/chat/voice_message.dart';
import 'package:resonchat/ui_features/chat/voice_playback.dart';
import 'package:resonchat/ui_features/chat/voice_preview.dart';
import 'package:resonchat/ui_features/chat/xmpp/chat_subscription_banner.dart';
import 'package:resonchat/ui_features/chats/chats_viewmodel.dart';
import 'package:resonchat/ui_features/chats/search.dart';
import 'package:resonchat/ui_features/chats/unread.dart';
import 'package:resonchat/ui_features/contacts/last_seen.dart';
import 'package:resonchat/ui_features/contacts/xmpp/subscription.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/profile/chat_preferences.dart';
import 'package:resonchat/ui_features/room/join_room_sheet.dart';
import 'package:resonchat/ui_features/security/xmpp/track_dialogs.dart';
import 'package:resonchat/ui_features/settings/automation_page.dart';

class ChatPage extends ConsumerStatefulWidget {
  ChatPage(this.selection, {this.embedded = false})
    : super(key: ValueKey(selection.chatKey));

  final OpenChatArgs selection;
  String get chatJid => selection.chatKey;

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
  late final _scroll = TranscriptScrollController(
    onManualScroll: () {
      _didInitialScroll = true;
      _followNewest = false;
      _returnOffset = null;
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

  /// The same ordered rows used by the list, including thread filtering.
  List<TranscriptRow> _rows = const [];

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
    scrollToRow(
      controller: _scroll,
      key: focus == null ? _unreadDividerKey : _focusMessageKey,
      locate: () => (
        index: focus == null
            ? unreadDividerIndexIn(_rows)
            : focusRowIndexIn(_rows, focus),
        count: _rows.length,
      ),
      animate: animate,
      onDone: _markReadIfVisible,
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
    _rememberReadingPosition();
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

  Future<void> _openInChatSearch({bool calendar = false}) async {
    final hit = await AppNavigator.of(context)
        .openSearch(chatJid: widget.chatJid, calendar: calendar);
    if (!mounted || hit == null) return;
    if (hit.chatKey != widget.chatJid) {
      openChat(context, hit.chatKey, focusMessageAnchor: hit.messageAnchor);
      return;
    }
    await _jumpToHit(hit);
  }

  Future<void> _jumpToHit(SearchHit hit) async {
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

  int _menuRequest = 0;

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
    _focusMessageAnchor = widget.selection.focusMessageAnchor;
    _applySelectedThread();
    _scroll.addListener(_onScroll);
    _focus.addListener(_onComposerFocus);
    _bindViewModel();
    sharedDraft.addListener(_checkShare);
    _checkShare();
    unawaited(_loadOlderExhausted());
    unawaited(_restoreQuickReactions());
    HardwareKeyboard.instance.addHandler(_onSelectionHardwareKey);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateThreadFromLastMessage();
      // A message left on the clock by an earlier disconnected send must not
      // stay there forever now that the app is running again.
      unawaited(
        _vm.reconcileStaleWaiting(reason: context.l10n.notConnectedTryAgain),
      );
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
      unawaited(_copySelection());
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

  /// Attaches to the view model for [ChatPage.chatJid]: the provider build
  /// starts its subscriptions; here we only listen for what needs a snackbar.
  void _bindViewModel() {
    _vm = ref.read(chatViewModelProvider(widget.chatJid).notifier);
    if (_lockThread) {
      unawaited(_vm.matrixTimeline?.loadThread(_currentThreadId));
    }
    _draftReady = _restoreDraft(_vm);
    _stickerPacks = _vm.watchStickerPacks();
    _failureNoticeSub?.cancel();
    _noticeSub?.cancel();
    _failureNoticeSub = _vm.failureNotices.listen(_onFailureNotice);
    _noticeSub = _vm.notices.listen(_showNotice);
  }

  @override
  void didUpdateWidget(ChatPage oldWidget) {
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
      final found = _messageForFocus(anchor);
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
    final body = [
      l10n.messageNotDeliveredBody(reason),
      if (notMutual)
        l10n.subscriptionDeliveryHint(
          mutual?.summary(l10n) ?? l10n.subscriptionUnknown,
        ),
    ].join('\n\n');
    showAdaptiveForm<void>(
      size: FormSize.confirmation,
      context: context,
      builder: (context) => AdaptiveDialog(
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
    HardwareKeyboard.instance.removeHandler(_onSelectionHardwareKey);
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
    if (mounted && exhausted) _olderExhausted = true;
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final atBottom = _scroll.nearLatest;
    if (atBottom != _atBottom) setState(() => _atBottom = atBottom);
    // Reaching the newest row is what "read" means while the chat is open.
    // Without this the unread badge and divider survived until the page was
    // left, so a reply the user was looking at still counted as unread.
    if (atBottom) {
      _returnOffset = null;
      _markReadIfVisible();
    }
  }

  void _rememberReadingPosition() {
    if (!_didInitialScroll || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions || position.extentBefore <= 80) {
      _returnOffset = null;
      return;
    }
    _returnOffset = _scroll.offset;
  }

  void _returnToPreviousPosition() {
    final offset = _returnOffset;
    if (offset == null || !_scroll.hasClients) {
      _followToBottom();
      return;
    }
    final position = _scroll.position;
    final target = offset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final isCurrent = _scroll.beginJump();
    setState(() => _returnOffset = null);
    final duration = motionDuration(context, kMotionBase);
    if (duration == Duration.zero) {
      position.jumpTo(target);
      if (isCurrent()) _markReadIfVisible();
      return;
    }
    unawaited(
      position
          .animateTo(target, duration: duration, curve: kMotionBaseCurve)
          .whenComplete(() {
            if (mounted && isCurrent()) _markReadIfVisible();
          }),
    );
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
  Future<void> _markReadIfVisible() async {
    if (!mounted ||
        _markingRead ||
        !_didInitialScroll ||
        _lockThread ||
        !_scroll.nearLatest ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        !_routeVisible) {
      return;
    }
    if (!_atBottom) setState(() => _atBottom = true);
    final latest = _renderedLatest;
    if (latest == null) return;
    final newest = (latest.id, latest.serverId);
    if (_lastReadMessageId == newest) return;
    _markingRead = true;
    try {
      await _vm.markRead(latest);
      _lastReadMessageId = newest;
    } catch (_) {
      // Leave this row eligible on the next visibility change. Retrying
      // immediately here would spin while the connection is down.
    } finally {
      _markingRead = false;
    }
    final next = _renderedLatest;
    if (mounted && next != null && (next.id, next.serverId) != newest) {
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
      unawaited(_vm.timeline.setOlderHistoryExhausted(true));
    }
  }

  void _followToBottom({bool animate = true}) {
    scrollToLatest(
      controller: _scroll,
      animate: animate,
      onDone: _markReadIfVisible,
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
        final found = _messageForFocus(focus);
        if (found == null) {
          unawaited(_missingFocus(focus));
        } else {
          _focusAndScrollTo(found, animate: false);
        }
      } else if (unreadDividerIndexIn(_rows) != null) {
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
    setState(() {
      _stickersOpen = next;
      _nextAsImage = null;
    });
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
    final mime = lookupMimeType(picked.name, headerBytes: bytes) ?? 'image/png';
    if (!isImageMime(mime, picked.name)) return;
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
            Image.memory(
              bytes,
              height: 104,
              cacheHeight: 208,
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
    final crop = await showAdaptiveForm<Uint8List>(
      context: context,
      size: FormSize.large,
      builder: (_) => StickerCropEditor(bytes),
    );
    if (!mounted || crop == null || owner != _vm) return null;
    return (choice: choice, crop: crop);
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
      threadId: _currentThreadId,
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
    final messenger = ScaffoldMessenger.of(context);
    final failure = result.failure;
    if (failure != null || result.record == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            failure == null
                ? l10n.stickerPackNotFound
                : _stickerPackError(l10n, failure),
          ),
        ),
      );
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text(l10n.stickerPackImported)));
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
    final messenger = ScaffoldMessenger.of(context);
    final failure = publish.failure;
    if (failure != null) {
      messenger.showSnackBar(
        SnackBar(content: Text(_stickerPackError(l10n, failure))),
      );
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text(l10n.stickerPackPublished)));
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.stickerPackNetwork)));
    }
  }

  Future<void> _shareStickerPack(StickerPackRecord record) async {
    await Clipboard.setData(ClipboardData(text: record.uri));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.stickerPackLinkCopied)));
  }

  Future<void> _showAttachMenu(BuildContext anchor) async {
    final l10n = context.l10n;
    final entries = {
      'image': (Icons.photo_library_outlined, l10n.images),
      'file': (Icons.attach_file, l10n.files),
      'location': (Icons.location_on_outlined, l10n.location),
      'paste': (Icons.paste, l10n.pasteAttachment),
    };
    final choice = await pickOption(
      anchor,
      title: l10n.attachFile,
      options: entries.keys,
      leading: (key) => Icon(entries[key]!.$1),
      label: (key) => entries[key]!.$2,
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
    final point = await showAdaptiveForm<GeoPoint>(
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
      final result = await showAdaptiveForm<PreparedPhoto>(
        size: FormSize.large,
        context: context,
        builder: (_) => PhotoEditor((bytes: bytes, name: name)),
      );
      if (!mounted || result == null || owner != _vm) return;
      bytes = result.bytes;
      name = result.name;
    }
    final cleaned = await prepareMediaForSend(context, bytes);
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
    final send = await showAdaptiveForm<bool>(
      size: FormSize.large,
      context: context,
      builder: (ctx) => AdaptiveDialog(
        scrollable: false,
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
            child: Text(ctx.l10n.sendAction),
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

  Future<void> _schedule() async {
    final raw = _input.text;
    final chat = _chatRef;
    if (_ui.sending || raw.trim().isEmpty) return;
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
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.messageScheduled)));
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

    final body = await prepareBodyForSend(context, raw);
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
    final id = await showAdaptiveForm<String>(
      context: context,
      size: FormSize.large,
      builder: (_) => PinnedSheet(chatJid: widget.chatJid, onUnpin: _vm.unpin),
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
    _adoptThreadForReply(message);
    setState(() {
      _replyingTo = (
        id: message.eventId,
        body: body,
        author: _replyAuthorFor(message),
      );
      _editingId = null;
      _editingBody = '';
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
    if (_selectionMode || _editingId != null || _replyingTo != null) return;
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
    setState(() {
      _editingId = target!.eventId;
      _editingBody = target.body;
      _replyingTo = null;
    });
  }

  /// Telegram Desktop Ctrl+Up / Ctrl+Down: cycle the reply target through
  /// the visible transcript (-1 older, +1 newer; past the newest clears).
  void _cycleReply(int direction) {
    if (_selectionMode || _editingId != null) return;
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
    } else if (_editingId != null) {
      setState(() {
        _editingId = null;
        _editingBody = '';
      });
    } else if (_replyingTo != null) {
      _clearReply();
    } else if (_stickersOpen) {
      setState(() => _stickersOpen = false);
    }
  }

  Future<void> _openChatProfile() => openConversationProfile(
    context,
    chatJid: widget.chatJid,
    embedded: widget.embedded,
    focus: _focus,
    group: _ui.isGroup,
  );

  /// Long-press on a message: the context menu, then whatever it leads to.
  Future<void> _showMessageMenu(
    ChatMessage message,
    String body,
    Rect anchor,
  ) async {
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
      pinned: pinned,
      canSaveFile: isFileMessage && mediaStore.existsSync(message.localPath),
      canSaveSticker: canSaveChatImageToStickers(message),
      canAddStickerPack:
          !_vm.isMatrix && !message.retracted && stickerPackUri.isNotEmpty,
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
        _startReply(message, body);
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
        await _vm.togglePinned(message.eventId);
        if (mounted) setState(() {});
      case MessageAction.edit:
        setState(() {
          _editingId = message.eventId;
          _editingBody = body;
          _replyingTo = null;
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

  /// Retracts [message]; the view model applies it locally only after the
  /// send succeeded.
  Future<void> _doRetract(ChatMessage message) async {
    final sent = await _vm.retractMessage(message.eventId);
    if (!mounted) return;
    if (!sent) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.cannotRetractUnsentMessage)),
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
      confirm: sendConfirmation(context),
      l10n: context.l10n,
    );
    if (!mounted || _editingId != targetId) return;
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
        _editingId = null;
        _editingBody = '';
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
  ) async {
    if (!mounted) return;
    if (!_selectionMode) {
      await _showMessageMenu(message, body, anchor);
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
    final pinnedIds =
        ref.read(pinnedIdsProvider(widget.chatJid)).value ?? const <String>[];
    final canPin = ids.any((id) => !pinnedIds.contains(id));
    final canUnpin = ids.any(pinnedIds.contains);
    final canReply =
        target != null &&
        !target.retracted &&
        !target.security.decryptionFailed &&
        target.eventId.isNotEmpty;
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
        await _copySelection();
      case MessageAction.forwardSelected:
        await _forwardSelection(context, globalAnchor: anchor);
      case MessageAction.pinSelected:
        await _setSelectionPinned(true);
      case MessageAction.unpinSelected:
        await _setSelectionPinned(false);
      case MessageAction.retractSelected:
        await _deleteSelection();
      case MessageAction.clearSelection:
        _clearSelection();
      default:
        break;
    }
  }

  Future<void> _setSelectionPinned(bool pinned) async {
    final ids = List<String>.from(_selection);
    if (ids.isEmpty) return;
    final pinnedIds =
        ref.read(pinnedIdsProvider(widget.chatJid)).value ?? const <String>[];
    for (final id in ids) {
      if (pinned && !pinnedIds.contains(id)) {
        await _vm.togglePinned(id);
      } else if (!pinned && pinnedIds.contains(id)) {
        await _vm.unpin(id);
      }
    }
    if (!mounted) return;
    setState(() {});
    _clearSelection();
  }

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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.nothingToForward)));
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
  Future<String?> _askForwardComment() async {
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
            child: Text(l10n.sendAction),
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
    final target = await showAdaptiveForm<String>(
      context: context,
      size: FormSize.large,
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
    final target = await showAdaptiveForm<String>(
      context: context,
      size: FormSize.large,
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
    _showNotice(context.l10n.messageNotSent);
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
              ? l10n.historyLoadFailed
              : l10n.loadedArchivedMessages(count),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
    final activities = _showRoomActivity
        ? ref.watch(roomActivityProvider(widget.chatJid)).value
        : null;
    final history = _showCallHistory
        ? ref.watch(callHistoryProvider(widget.chatJid)).value
        : null;
    final callEntry = ref.watch(callEntryProvider(_chatRef));
    final pinnedIds =
        ref.watch(pinnedIdsProvider(widget.chatJid)).value ?? const <String>[];
    ChatMessage? pinnedPreview;
    if (pinnedIds.isNotEmpty) {
      for (final message in messages.value ?? const <ChatMessage>[]) {
        if (!message.retracted && pinnedIds.contains(message.eventId)) {
          pinnedPreview = message;
          break;
        }
      }
    }
    _renderedLatest = messages.value?.lastOrNull;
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
    // Only the outgoing row can consume a pending send. A concurrent
    // incoming message or receipt must not trigger a jump.
    ref.listen(messagesProvider(widget.chatJid), (previous, next) {
      if (!_followNewest) return;
      final latest = next.value?.lastOrNull;
      if (latest == null ||
          latest.incoming ||
          latest.id == previous?.value?.lastOrNull?.id) {
        return;
      }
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
    final desktop = widget.embedded;
    // Read before the inner Scaffold consumes the keyboard insets.
    final visibleHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).vertical;
    final stickerHeight = (visibleHeight * .45).clamp(180.0, 280.0);
    final tools = [
      if (!desktop)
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
    ];
    // Use the remaining pane width after resizing the list.
    final toolbarHeight = desktop
        ? desktopChatToolbarHeight(context)
        : AppDimens.twoLineHeight(context, 60);
    Widget mobileHeader() {
      final capsule = scheme.surfaceContainerLow;
      final entries = <({IconData icon, String label, VoidCallback run})>[
        if (callEntry != null)
          (
            icon: callEntry.active
                ? Icons.phone_in_talk
                : ui.isGroup
                ? Icons.groups_outlined
                : Icons.call_outlined,
            label: callEntry.label(l10n, group: ui.isGroup),
            run: () => unawaited(callEntry.dial(context, group: ui.isGroup)),
          ),
        if (_vm.xmpp == null || !ui.isGroup || ui.mucEncryptable)
          (
            icon: (track?.enabled ?? false)
                ? Icons.lock_outline
                : Icons.lock_open_outlined,
            label: track?.label ?? l10n.encryption,
            run: () {
              if (_vm.xmpp == null) {
                unawaited(_openChatProfile());
              } else {
                unawaited(showTrackPicker(context, ref, widget.chatJid));
              }
            },
          ),
        for (final (icon, label, run) in tools)
          (icon: icon, label: label, run: run),
        (icon: Icons.info_outline, label: l10n.details, run: _openChatProfile),
      ];
      final subtitle = ui.isGroup
          ? (peerTyping == TypingState.composing
                ? l10n.typingIndicator
                : ui.room?.subtitle(l10n) ?? l10n.joining)
          : _peerStatusSubtitle(
              context,
              title,
              peerTyping,
              status: contactStatus(
                l10n,
                presence,
                fallback: _vm.isMatrix ? ui.room?.subtitle(l10n) : null,
              ),
            );
      return AppBar(
        toolbarHeight: toolbarHeight,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leadingWidth: 60,
        leading: Padding(
          padding: const EdgeInsetsDirectional.only(start: 10),
          child: Center(
            child: Material(
              color: capsule,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: IconButton(
                style: IconButton.styleFrom(
                  minimumSize: const Size(42, 42),
                  fixedSize: const Size(42, 42),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.arrow_back, size: 22),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
        ),
        titleSpacing: 4,
        title: Material(
          color: capsule,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => unawaited(_openChatProfile()),
            child: SizedBox(
              height: 46,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(6, 0, 10, 0),
                child: Row(
                  children: [
                    ContactAvatar(
                      jid: _peerJid,
                      chatKey: widget.chatJid,
                      title: title,
                      radius: 16,
                      hero: true,
                      showPresence: !ui.isGroup,
                      presence: presence?.show,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w400,
                              color: scheme.onSurfaceVariant,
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
              ),
            ),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Center(
              child: MenuAnchor(
                style: const MenuStyle(
                  alignment: AlignmentDirectional.bottomEnd,
                ),
                alignmentOffset: const Offset(-4, 6),
                menuChildren: [
                  for (final entry in entries)
                    MenuItemButton(
                      leadingIcon: Icon(entry.icon, size: 20),
                      onPressed: entry.run,
                      child: Text(entry.label),
                    ),
                ],
                builder: (context, controller, _) => Material(
                  color: capsule,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: IconButton(
                    style: IconButton.styleFrom(
                      minimumSize: const Size(42, 42),
                      fixedSize: const Size(42, 42),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.more_vert, size: 22),
                    tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                    onPressed: () => controller.isOpen
                        ? controller.close()
                        : controller.open(),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    Widget header(bool compact, Widget? membersToggle) {
      if (!desktop && !_selectionMode) return mobileHeader();
      return AppBar(
        toolbarHeight: toolbarHeight,
        backgroundColor: desktop ? scheme.surface : null,
        foregroundColor: desktop ? scheme.onSurface : null,
        titleTextStyle: desktop
            ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)
            : null,
        actionsIconTheme: desktop
            ? IconThemeData(size: 20, color: scheme.onSurfaceVariant)
            : null,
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
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => unawaited(_openChatProfile()),
                child: Row(
                  children: [
                    ContactAvatar(
                      jid: _peerJid,
                      chatKey: widget.chatJid,
                      title: title,
                      radius: desktop ? 16 : AppDimens.avatarChat / 2,
                      hero: !desktop,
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
                                      : ui.room?.subtitle(l10n) ?? l10n.joining)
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
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w400,
                              color: scheme.onSurfaceVariant,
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
              ),
        actions: _selectionMode
            ? [
                IconButton(
                  icon: const Icon(Icons.copy),
                  tooltip: l10n.copyText,
                  onPressed: _copySelection,
                ),
                Builder(
                  builder: (anchor) => IconButton(
                    icon: const Icon(Icons.forward),
                    tooltip: l10n.forward,
                    onPressed: () => _forwardSelection(anchor),
                  ),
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
                        ? null
                        : () => showTrackPicker(context, ref, widget.chatJid),
                  ),
                if (desktop)
                  IconButton(
                    tooltip: l10n.searchInChat,
                    icon: const Icon(Icons.search),
                    onPressed: _openInChatSearch,
                  ),
                if (!compact)
                  for (final (icon, label, run) in tools)
                    IconButton(
                      icon: Icon(icon),
                      tooltip: label,
                      onPressed: run,
                    ),
                ?membersToggle,
                if (compact)
                  PopupMenuButton<VoidCallback>(
                    icon: const Icon(Icons.more_vert),
                    onSelected: (action) => action(),
                    itemBuilder: (context) => [
                      for (final (icon, label, run) in [
                        ...tools,
                        (Icons.info_outline, l10n.details, _openChatProfile),
                      ])
                        PopupMenuItem(
                          value: run,
                          child: Row(
                            children: [
                              Icon(icon),
                              const SizedBox(width: 12),
                              Flexible(child: Text(label)),
                            ],
                          ),
                        ),
                    ],
                  )
                else
                  IconButton(
                    icon: const Icon(Icons.more_vert),
                    tooltip: l10n.details,
                    onPressed: _openChatProfile,
                  ),
              ],
      );
    }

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
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(toolbarHeight),
              child: LayoutBuilder(
                builder: (_, box) => header(box.maxWidth < 740, membersToggle),
              ),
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
              child: Stack(
                children: [
                  ChatWallpaper(
                    chatJid: _peerJid,
                    appearance: appearance,
                    base: scheme.surface,
                    accent: scheme.primary,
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
                        if (pinnedIds.isNotEmpty)
                          _PinnedMessageBanner(
                            count: pinnedIds.length,
                            body: pinnedPreview?.body.trim().isNotEmpty == true
                                ? pinnedPreview!.body.trim()
                                : pinnedPreview?.mediaName.isNotEmpty == true
                                ? pinnedPreview!.mediaName
                                : null,
                            onTap: () => unawaited(_showPinned()),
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
                                  _rows = buildTranscriptRows(
                                    visible,
                                    history: history ?? const [],
                                    activities: activities ?? const [],
                                    readAt: chatRow?.lastReadAt,
                                    unreadCount: chatRow?.unreadCount ?? 0,
                                    loadingOlder: _loadingOlder,
                                  );
                                  if (visible.isEmpty &&
                                      (activities == null ||
                                          activities.isEmpty) &&
                                      (history == null || history.isEmpty)) {
                                    final focus = _focusMessageAnchor;
                                    if (!_didInitialScroll && focus != null) {
                                      _didInitialScroll = true;
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                            if (mounted) {
                                              unawaited(_missingFocus(focus));
                                            }
                                          });
                                    }
                                    return ExpressiveEmptyState(
                                      icon: Icons.chat_bubble_outline,
                                      title: context.l10n.noMessagesYet,
                                    );
                                  }
                                  if (!_didInitialScroll) {
                                    _ensureInitialScroll();
                                  } else if (!_lockThread && _routeVisible) {
                                    _scheduleReadCheck();
                                  }
                                  return NotificationListener<
                                    ScrollNotification
                                  >(
                                    onNotification: _scroll.handleNotification,
                                    child: ChatMessageList(
                                      chatKey: widget.chatJid,
                                      rows: _rows,
                                      messages: visible,
                                      quickReaction: _quickReactions.first,
                                      onSwipeReply: _startReply,
                                      quoteSources: _lockThread ? list : null,
                                      showThreadFeature: threadsOn,
                                      scroll: _scroll,
                                      onRetryDecrypt: () => _loadHistory(),
                                      onReact: _toggleReaction,
                                      onMenu: _showMessageMenu,
                                      onSecondaryMenu:
                                          _showMessageSecondaryMenu,
                                      onToggleSelected: _toggleSelected,
                                      selectingMessageId: _selectingMessageId,
                                      onTextSelectionChanged: (slice) {
                                        _selectedSlice = slice;
                                      },
                                      onMentionNick: _mentionOccupant,
                                      onOccupantAvatarLongPress:
                                          _openMemberActions,
                                      selectionMode: _selectionMode,
                                      selectedIds: _selection,
                                      translations: _translations,
                                      incomingTranslations: _stanzaTranslations(
                                        context,
                                      ),
                                      outgoingOriginals: _outgoingOriginals(),
                                      translatingIds: _translating,
                                      unreadDividerKey: _unreadDividerKey,
                                      focusMessageAnchor: _focusMessageAnchor,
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
                                    ),
                                  );
                                },
                                loading: () => const Center(
                                  child: CircularProgressIndicator(),
                                ),
                                error: (e, _) => Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Text(
                                      '$e',
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.bodyLarge
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                ),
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
                                child: PageTransitionSwitcher(
                                  duration: motionDuration(
                                    context,
                                    kMotionFast,
                                  ),
                                  layoutBuilder: pageTransitionLayout(
                                    alignment: Alignment.center,
                                  ),
                                  transitionBuilder:
                                      (child, primary, secondary) =>
                                          FadeThroughTransition(
                                            animation: primary,
                                            secondaryAnimation: secondary,
                                            fillColor: Colors.transparent,
                                            child: child,
                                          ),
                                  child: !_selectionMode && !_atBottom
                                      ? _scrollButton(
                                          tg,
                                          chatRow?.unreadCount ?? 0,
                                        )
                                      : const SizedBox.shrink(
                                          key: ValueKey('scroll-button-hidden'),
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
                            color: scheme.secondaryContainer,
                            child: ListTile(
                              dense: true,
                              leading: Icon(
                                Icons.lock_outline,
                                color: scheme.onSecondaryContainer,
                                size: 20,
                              ),
                              title: Text(
                                l10n.privateMessageTo(ui.mucPmNick ?? ''),
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.onSecondaryContainer,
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
                          visible: threadsOn && (!_vm.isMatrix || _lockThread),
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
                                          color: scheme.primary,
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
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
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
                            onCancel: () => setState(() => _replyingTo = null),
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
                        AnimatedSize(
                          duration: motionDuration(context, kMotionBase),
                          curve: kMotionBaseCurve,
                          alignment: Alignment.bottomCenter,
                          child: PageTransitionSwitcher(
                            duration: motionDuration(context, kMotionBase),
                            layoutBuilder: pageTransitionLayout(
                              alignment: Alignment.bottomCenter,
                            ),
                            transitionBuilder: (child, primary, secondary) =>
                                FadeThroughTransition(
                                  animation: primary,
                                  secondaryAnimation: secondary,
                                  fillColor: Colors.transparent,
                                  child: child,
                                ),
                            child: _selectionMode
                                ? const SizedBox.shrink(
                                    key: ValueKey('selection-composer'),
                                  )
                                : _editingId != null
                                ? EditComposer(
                                    key: const ValueKey('edit-composer'),
                                    desktop: desktop,
                                    initialText: _editingBody,
                                    onSubmit: _submitCorrection,
                                    onCancel: () => setState(() {
                                      _editingId = null;
                                      _editingBody = '';
                                    }),
                                  )
                                : ChatInputBar(
                                    key: const ValueKey('message-composer'),
                                    desktop: desktop,
                                    availableHeight:
                                        visibleHeight -
                                        (_stickersOpen ? stickerHeight : 0),
                                    controller: _input,
                                    focusNode: _focus,
                                    onChanged: _vm.onInputChanged,
                                    onSend: _send,
                                    onSchedule:
                                        _replyingTo == null &&
                                            ui.mucPmNick == null &&
                                            !(_threadsEnabled &&
                                                _currentThreadId.isNotEmpty)
                                        ? _schedule
                                        : null,
                                    onAttach: (anchor) =>
                                        unawaited(_showAttachMenu(anchor)),
                                    onVoice: _sendVoice,
                                    onPaste: () => _paste(textFallback: true),
                                    onStickers: _toggleStickers,
                                    stickersOpen: _stickersOpen,
                                    attachEnabled: attachEnabled,
                                    onEditLast: _editLastMessage,
                                    onReplyCycle: _cycleReply,
                                    onEscape: _onComposerEscape,
                                  ),
                          ),
                        ),
                        MotionCollapse(
                          visible:
                              _stickersOpen &&
                              !_selectionMode &&
                              _editingId == null,
                          child: SizedBox(
                            height: stickerHeight,
                            child: StickerPanel(
                              key: ValueKey(_vm.stickerLibrary),
                              library: _vm.stickerLibrary,
                              packs: _stickerPacks,
                              onInsert: _insertStickerText,
                              asImage:
                                  _nextAsImage ??
                                  ref.watch(stickersAsImagesProvider),
                              onModeChanged: (value) =>
                                  setState(() => _nextAsImage = value),
                              onSend: _sendSticker,
                              onAdd: _addStickerFromFile,
                              onLoadPackItem: _vm.stickerPackItemBytes,
                              onSavePackItem: (bytes) => unawaited(
                                _saveStickerBytes(
                                  bytes,
                                  stickerMimeType(bytes),
                                ),
                              ),
                              onImportPack: _vm.isMatrix
                                  ? null
                                  : () => unawaited(_importStickerPack()),
                              onPublishAlbum: _vm.isMatrix
                                  ? null
                                  : _publishStickerAlbum,
                              onRemovePack: (record) =>
                                  unawaited(_removeStickerPack(record)),
                              onSharePack: (record) =>
                                  unawaited(_shareStickerPack(record)),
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
      onCopy: _selectionMode ? () => unawaited(_copySelection()) : null,
      onDelete: _selectionMode ? () => unawaited(_deleteSelection()) : null,
      child: DesktopChatColumns(
        chat: _chatRef,
        conversation: conversation,
        members: ui.isGroup ? ui.room?.memberList(_openMemberActions) : null,
      ),
    );
  }

  /// The scroll button, which is one of two things depending on whether there is
  /// anything unread.
  Widget _scrollButton(AppColors tg, int unread) {
    final l10n = context.l10n;
    final returning = _returnOffset != null;
    final hasUnreadDivider =
        !returning && unread > 0 && _unreadDividerKey.currentContext != null;
    final scheme = Theme.of(context).colorScheme;
    final background = returning
        ? scheme.secondaryContainer
        : hasUnreadDivider
        ? scheme.primary
        : scheme.surfaceContainerHigh;
    final foreground = returning
        ? scheme.onSecondaryContainer
        : hasUnreadDivider
        ? scheme.onPrimary
        : scheme.primary;
    final label = returning
        ? l10n.returnToPreviousPosition
        : hasUnreadDivider
        ? l10n.jumpToFirstUnread
        : l10n.scrollToLatest;
    final key = returning
        ? 'scroll-to-previous'
        : hasUnreadDivider
        ? 'scroll-to-unread'
        : 'scroll-to-latest';
    return Tooltip(
      key: ValueKey(key),
      message: label,
      child: Material(
        color: background,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          label: label,
          child: InkWell(
            onTap: returning
                ? _returnToPreviousPosition
                : hasUnreadDivider
                ? () => _jumpToRow()
                : _followToBottom,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(
                returning
                    ? Icons.undo
                    : hasUnreadDivider
                    ? Icons.keyboard_double_arrow_up
                    : Icons.keyboard_arrow_down,
                size: 20,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Nagram/Telegram pinned-message strip: a tonal capsule with an accent bar.
class _PinnedMessageBanner extends StatelessWidget {
  const _PinnedMessageBanner({
    required this.count,
    required this.body,
    required this.onTap,
  });

  final int count;
  final String? body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final preview = (body ?? '').trim().isNotEmpty
        ? body!.trim()
        : l10n.pinnedMessageUnavailable;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppDimens.cardRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 30,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        count > 1
                            ? '${l10n.pinnedMessages} · $count'
                            : l10n.pinnedMessages,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurface,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.push_pin_outlined,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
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
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: Theme.of(context).colorScheme.onSurface),
              ),
            ),
            if (onDetails != null)
              TextButton(onPressed: onDetails, child: Text(l10n.details)),
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 18),
              tooltip: l10n.close,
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
    return AdaptiveDialog(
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
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.sendAction)),
      ],
    );
  }
}
