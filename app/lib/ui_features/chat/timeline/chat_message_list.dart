// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
// Transcript list for an open chat: day separators, unread divider, bubbles.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/muc/occupant_nick.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/translation_labels.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/calls/call_history_tile.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/chat_translations.dart';
import 'package:resonchat/ui_features/chat/composer/chat_nicks.dart';
import 'package:resonchat/ui_features/chat/matrix/polls_page.dart';
import 'package:resonchat/ui_features/chat/message/loaded_reply_targets.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chat/message/reply_quote.dart';
import 'package:resonchat/ui_features/chat/room_presentation.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_scroll.dart';
import 'package:resonchat/ui_features/chat/timeline/message_merge.dart';
import 'package:resonchat/ui_features/chat/timeline/room_activity_tile.dart';
import 'package:resonchat/ui_features/chat/timeline/thread_identicon.dart';
import 'package:resonchat/ui_features/chat/timeline/transcript_notice.dart';
import 'package:resonchat/ui_features/chat/timeline/transcript_rows.dart';
import 'package:resonchat/ui_features/chats/unread.dart';

/// ChatMessage list with day separators and an unread marker.
class ChatMessageList extends ConsumerStatefulWidget {
  const ChatMessageList({
    super.key,
    required this.chatKey,
    required this.canViewRetracted,
    required this.transcript,
    required this.scroll,
    required this.onReact,
    required this.onMenu,
    this.onLongSelect,
    this.onSecondaryMenu,
    required this.onToggleSelected,
    required this.onMentionNick,
    required this.onOccupantAvatarLongPress,
    this.onPrivateAvatar,
    required this.selectionMode,
    required this.selectedIds,
    this.incomingTranslations = const {},
    this.outgoingOriginals = const {},
    required this.unreadDividerKey,
    required this.focusMessageAnchor,
    required this.focusMessageKey,
    this.highlightMessageAnchor,
    required this.onReplyTap,
    required this.onForwardTap,
    required this.bubbleStyle,
    required this.isGroup,
    required this.groupReads,
    required this.room,
    required this.highlightNicks,
    required this.peerName,
    required this.selfNick,
    this.showThreadFeature = false,
    this.onSwipeReply,
    this.padding = const EdgeInsets.symmetric(vertical: 8),
  });

  final Transcript transcript;
  final String chatKey;
  final bool canViewRetracted;
  List<ChatMessage> get messages => transcript.messages;

  /// When true, show Github-style thread identicons on bubbles that have a
  /// RFC 6121 `<thread/>` id (monocles `show_thread_feature`).
  final bool showThreadFeature;

  /// Swipe-right reply callback: (message, reply body).
  final void Function(ChatMessage message, String body)? onSwipeReply;
  final TranscriptScrollController scroll;
  final EdgeInsetsGeometry padding;

  /// Toggling one emoji on one message. Takes the addressable id, because that
  /// is what a reaction refers to.
  final void Function(String targetId, String emoji) onReact;

  /// Menu trigger with the bubble bounds and optional tap in global coordinates.
  final void Function(
    ChatMessage message,
    String body,
    Rect anchor, {
    Offset? pointer,
  })
  onMenu;

  /// Mobile touch long-press enters multi-select instead of opening [onMenu].
  final void Function(ChatMessage message)? onLongSelect;

  /// Desktop right-click on one message. A separate callback so multi-select
  /// can open the selection menu while touch long-press keeps its behaviour.
  final void Function(
    ChatMessage message,
    String body,
    Rect anchor,
    Offset globalPosition,
  )?
  onSecondaryMenu;

  /// Toggling a message in the selection.
  final void Function(ChatMessage message) onToggleSelected;

  /// Conversations contact-picture tap → insert `nick:` / `, nick` in composer.
  final void Function(String nick) onMentionNick;

  /// Long-press occupant avatar → member action sheet (not message menu).
  final MemberSelection onOccupantAvatarLongPress;
  final ValueChanged<RoomRecipient>? onPrivateAvatar;

  /// Whether the chat is in selection mode, so a tap selects rather than acts.
  final bool selectionMode;

  /// The stanza ids currently selected, in the order they were picked.
  final List<String> selectedIds;

  /// XEP-0171 / peertrans text already on a stanza, keyed by stanza id.
  ///
  /// Shown without a long-press when the language matches the UI. On a
  /// message this device replaced before sending, the local original wins.
  /// An explicit manual translation wins over both.
  final Map<String, BubbleTranslation> incomingTranslations;

  /// Original text of a message this device replaced before sending.
  ///
  /// The bubble is the translation that went out. This line sits where a
  /// translation of somebody else's message would sit.
  final Map<String, String> outgoingOriginals;

  /// Key the unread divider is built with, so the page can scroll to it.
  final GlobalKey unreadDividerKey;

  /// Search / deep-link / reply-jump target; when set, that row gets
  /// [focusMessageKey].
  final String? focusMessageAnchor;

  final GlobalKey focusMessageKey;

  /// Brief flash after jumping here from a reply card (monocles highlight).
  final String? highlightMessageAnchor;

  /// An empty anchor means the quoted message could not be identified.
  final void Function(String anchor) onReplyTap;

  /// Tap a forward card → open/join origin; [roomStanzaId] only for MUC jump.
  final void Function(String forwardFromJid, String roomStanzaId) onForwardTap;

  /// Corner shape of the bubbles, from this conversation's appearance.
  final BubbleStyle bubbleStyle;

  /// MODE_MULTI: show occupant nicks above incoming bubbles.
  final bool isGroup;

  /// Private and non-anonymous: draw the read ring and record readers.
  final bool groupReads;

  /// Live room roster (avatar real JID + nick validity for mentions).
  final RoomPresentation? room;

  /// Our nick / localpart for bolding @-highlights in body text.
  final List<String> highlightNicks;

  /// 1:1 display name, used when they retract a message.
  final String peerName;

  /// Our room nick, so a moderation we issued reads as "you".
  final String selfNick;

  @override
  ConsumerState<ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends ConsumerState<ChatMessageList> {
  /// ChatMessage ids already present. Used to find the rows that are genuinely new
  /// rather than merely rebuilt (a status tick, a reaction, a translation).
  final Set<String> _known = <String>{};
  Set<String> _entering = <String>{};
  bool _seeded = false;

  /// Newest timestamp seen, so loading older history above the viewport does
  /// not make every restored row slide in.
  DateTime? _latest;

  static String _idOf(ChatMessage m) => 'row-${m.id}';

  Widget _entrance(ChatMessage m, Widget child) {
    final id = _idOf(m);
    return _MessageEntrance(
      key: ValueKey('message-entrance-$id'),
      animate: _entering.contains(id),
      child: child,
    );
  }

  @override
  void initState() {
    super.initState();
    if (widget.messages.isNotEmpty) _seed();
  }

  void _seed({bool animate = false}) {
    _seeded = true;
    _known.addAll(widget.messages.map(_idOf));
    if (widget.messages.isNotEmpty) {
      _latest = widget.messages.last.timestamp;
    }
    if (animate) {
      _entering = widget.messages.map(_idOf).toSet();
      _scheduleEntranceClear();
    }
  }

  /// Forget an entrance after the frame that started it.
  ///
  /// Otherwise a row that is disposed and rebuilt later (scrolled out and
  /// back) still carries `animate: true` and replays the slide.
  void _scheduleEntranceClear() {
    final scheduled = _entering;
    if (scheduled.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_entering, scheduled)) return;
      _entering = const <String>{};
    });
  }

  @override
  void didUpdateWidget(covariant ChatMessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatKey != widget.chatKey) {
      // Normally the page carries a key per chat, but do not inherit another
      // conversation's ids if that ever changes.
      _known.clear();
      _entering = const <String>{};
      _latest = null;
      _seeded = false;
      if (widget.messages.isNotEmpty) {
        _seed();
      } else {
        _seeded = true;
      }
      return;
    }
    if (identical(oldWidget.messages, widget.messages)) return;
    if (!_seeded) {
      if (widget.messages.isEmpty) {
        _seeded = true;
        return;
      }
      // The list was empty when it was built, so this is the first message of
      // a new conversation, not restored history: let it arrive like every
      // later one.
      _seed(animate: true);
      return;
    }
    final fresh = <String>{};
    var newest = _latest;
    for (final m in widget.messages) {
      final id = _idOf(m);
      if (_known.add(id) &&
          (_latest == null || !m.timestamp.isBefore(_latest!))) {
        fresh.add(id);
      }
      if (newest == null || m.timestamp.isAfter(newest)) newest = m.timestamp;
    }
    _latest = newest;
    _entering = fresh;
    _scheduleEntranceClear();
  }

  /// Prior bubble for merge chrome, or null when a separator broke the group.
  ChatMessage? _previousBubbleForMerge(List<TranscriptRow> rows, int index) {
    if (index == 0) return null;
    return rows[index - 1].message;
  }

  @override
  Widget build(BuildContext context) {
    final transcript = widget.transcript;
    final replyTargets = LoadedReplyTargets.watch(
      ref,
      canViewRetracted: widget.canViewRetracted,
      chatKey: widget.chatKey,
      isGroup: widget.isGroup,
      messages: transcript.source.messages,
    );
    final rows = transcript.rows;
    final selfLabel = widget.selfNick.isNotEmpty
        ? widget.selfNick
        : context.l10n.you;

    // reverse: index 0 = newest (visual bottom). Ascending [rows] are mapped
    // with length-1-i so open paints from the latest end immediately.
    return TranscriptList(
      controller: widget.scroll,
      findChildIndexCallback: (key) =>
          transcript.indexOf((key as ValueKey<Object>).value),
      padding: widget.padding,
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final ascendingIndex = rows.length - 1 - index;
        final row = rows[ascendingIndex];
        return KeyedSubtree(
          key: ValueKey<Object>(transcript.keyAt(index)),
          child: switch (row.kind) {
            TranscriptRowKind.activity => RoomActivityTile(row.activity!),
            TranscriptRowKind.call => CallHistoryTile(
              row.call!,
              chatKey: widget.chatKey,
              group: widget.isGroup,
            ),
            TranscriptRowKind.loadingOlder => const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
            TranscriptRowKind.date => DateSeparator(date: row.date!),
            TranscriptRowKind.unread => UnreadDivider(
              key: widget.unreadDividerKey,
            ),
            TranscriptRowKind.message => _buildMessageRow(
              context,
              m: row.message!,
              previousBubble: _previousBubbleForMerge(rows, ascendingIndex),
              transcript: transcript,
              replyTargets: replyTargets,
              selfLabel: selfLabel,
            ),
          },
        );
      },
    );
  }

  Widget _buildMessageRow(
    BuildContext context, {
    required ChatMessage m,
    required ChatMessage? previousBubble,
    required Transcript transcript,
    required LoadedReplyTargets? replyTargets,
    required String selfLabel,
  }) {
    Widget wrap(Widget child) {
      if (matchesFocusAnchor(m, widget.focusMessageAnchor)) {
        child = KeyedSubtree(key: widget.focusMessageKey, child: child);
      }
      return _entrance(m, child);
    }

    final isGroup = widget.isGroup;
    final peerName = widget.peerName;
    final selfNick = widget.selfNick;
    final chatKey = widget.chatKey;

    if (m.retracted) {
      final label = _retractionLabel(
        context.l10n,
        message: m,
        isGroup: isGroup,
        peerName: peerName,
        selfNick: selfNick,
      );
      return wrap(
        widget.canViewRetracted
            ? RetractedNotice(message: m, chatKey: chatKey, label: label)
            : TranscriptNotice(label),
      );
    }

    final mergeChrome =
        previousBubble != null && messagesMergeAcrossList(previousBubble, m);
    final hasForward = m.forwardBody.trim().isNotEmpty;
    final ReplyPresentation reply;
    if (hasForward) {
      reply = ReplyPresentation(body: m.body, quote: '', author: '');
    } else {
      final loaded = replyTargets?.resolve(m);
      final quoted = widget.canViewRetracted && m.replyTo.isNotEmpty
          ? transcript.quotedById[m.replyTo]
          : loaded?.target;
      final cleanBody = loaded?.cleanBody;
      reply = cleanBody != null
          ? ReplyPresentation(
              body: cleanBody,
              quote: context.l10n.previewRetracted,
              author: '',
            )
          : replyPresentation(
              m,
              quoted: quoted,
              isGroup: isGroup,
              peerName: peerName,
              selfLabel: selfLabel,
            );
    }
    final hasReply =
        !hasForward && (m.replyTo.isNotEmpty || reply.quote.isNotEmpty);
    final bubble = _ChatReactionBubble(
      peerName: peerName,
      chatKey: chatKey,
      message: m,
      onSwipeReply: widget.onSwipeReply,
      text: reply.body,
      replyBody: reply.quote,
      replyAuthor: reply.author,
      forwardFromJid: hasForward ? m.forwardFrom : '',
      forwardAuthor: hasForward ? m.forwardAuthor : '',
      forwardBody: hasForward ? m.forwardBody : '',
      forwardOriginId: hasForward ? m.forwardOriginId : '',
      selectionMode: widget.selectionMode,
      selected: widget.selectedIds.contains(m.eventId),
      highlighted: matchesFocusAnchor(m, widget.highlightMessageAnchor),
      bubbleStyle: widget.bubbleStyle,
      isGroup: isGroup,
      groupReads: widget.groupReads,
      room: widget.room,
      highlightNicks: widget.highlightNicks,
      showSenderChrome: !mergeChrome,
      showThreadFeature: widget.showThreadFeature,
      translation: m.incoming || m.editedAt != null
          ? widget.incomingTranslations[m.eventId]
          : _outgoingCaption(widget.outgoingOriginals[m.eventId]) ??
                widget.incomingTranslations[m.eventId],
      onReact: (emoji) => widget.onReact(m.eventId, emoji),
      onMenu: (body, anchor, {pointer}) =>
          widget.onMenu(m, body, anchor, pointer: pointer),
      onLongSelect: widget.onLongSelect == null || m.retracted
          ? null
          : () => widget.onLongSelect!(m),
      onSecondaryMenu: widget.onSecondaryMenu == null
          ? null
          : (body, anchor, globalPosition) =>
                widget.onSecondaryMenu!(m, body, anchor, globalPosition),
      onReplyTap: widget.selectionMode || !hasReply
          ? null
          : () => widget.onReplyTap(transcript.replyAnchor(m, reply.quote)),
      onForwardTap: widget.selectionMode || !hasForward
          ? null
          : () => widget.onForwardTap(m.forwardFrom, m.forwardOriginId),
      onToggleSelected: () => widget.onToggleSelected(m),
      onMentionNick: widget.onMentionNick,
      onOccupantAvatarLongPress: widget.onOccupantAvatarLongPress,
      onPrivateAvatar: widget.onPrivateAvatar,
    );
    return wrap(bubble);
  }
}

/// Fades and lifts one message the first time it appears.
///
/// Only rows that actually arrived while the chat was open are [animate]d;
/// rebuilding for a reaction or a receipt does not restart it, and rows that
/// scroll back into view after being disposed stay put.
class _MessageEntrance extends StatelessWidget {
  const _MessageEntrance({
    super.key,
    required this.animate,
    required this.child,
  });

  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      MotionEntrance(animate: animate, duration: kMotionBase, child: child);
}

/// A bubble plus whatever reactions its message carries.
///
/// Split out so the chips can come from their own provider: they change
/// whenever anyone reacts, which is independent of the message list rebuilding.
class _ChatReactionBubble extends ConsumerWidget {
  const _ChatReactionBubble({
    required this.chatKey,
    required this.message,
    this.onSwipeReply,
    required this.text,
    required this.replyBody,
    required this.replyAuthor,
    this.forwardFromJid = '',
    this.forwardAuthor = '',
    this.forwardBody = '',
    this.forwardOriginId = '',
    required this.selectionMode,
    required this.selected,
    this.highlighted = false,
    required this.bubbleStyle,
    required this.isGroup,
    required this.groupReads,
    required this.room,
    required this.highlightNicks,
    required this.peerName,
    required this.showSenderChrome,
    this.showThreadFeature = false,
    this.translation,
    required this.onReact,
    required this.onMenu,
    this.onLongSelect,
    this.onSecondaryMenu,
    this.onReplyTap,
    this.onForwardTap,
    required this.onToggleSelected,
    required this.onMentionNick,
    required this.onOccupantAvatarLongPress,
    required this.onPrivateAvatar,
  });

  final String chatKey;
  final ChatMessage message;
  final void Function(ChatMessage message, String body)? onSwipeReply;
  final bool showThreadFeature;

  /// The bubble text after removing the reply's leading quote block.
  final String text;

  /// Quote text for the reply card. May come from the body fallback or the
  /// row's stored copy when a target is gone.
  final String replyBody;

  /// Display name of the quoted message's author.
  final String replyAuthor;

  final String forwardFromJid;
  final String forwardAuthor;
  final String forwardBody;
  final String forwardOriginId;

  final bool selectionMode;
  final bool selected;
  final bool highlighted;
  final BubbleStyle bubbleStyle;
  final bool isGroup;
  final bool groupReads;
  final RoomPresentation? room;
  final List<String> highlightNicks;

  /// False when this row continues a Conversations merge group — hide nick
  /// and avatar, but keep the avatar gutter so bubbles stay aligned.
  final bool showSenderChrome;
  final String peerName;
  final BubbleTranslation? translation;
  final void Function(String emoji) onReact;
  final void Function(String body, Rect anchor, {Offset? pointer}) onMenu;
  final VoidCallback? onLongSelect;
  final void Function(String body, Rect anchor, Offset globalPosition)?
  onSecondaryMenu;

  // A text-only quote is split for display. Copy and forward still need the
  // entire original message, including its quote markers.
  String get _actionBody {
    final body = message.replyTo.isEmpty ? message.body : text;
    return forwardBody.isNotEmpty && body.trim().isEmpty ? forwardBody : body;
  }

  Widget _contactAvatar(WidgetRef ref) {
    final chat = ChatRef.tryParse(chatKey)!;
    if (message.incoming) {
      return ContactAvatar(
        chatKey: chatKey,
        jid: chat.conversationId,
        title: peerName,
        radius: 18,
      );
    }
    final account = ref.watch(accountSessionProvider(chat.accountId))?.account;
    return ContactAvatar(
      accountId: chat.accountId,
      jid: account?.userId ?? chat.accountId,
      title: account?.label ?? '',
      radius: 18,
    );
  }

  void _showReactors(BuildContext context, ReactionGroup reaction) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final session = resolveChatKey(chatKey).session;
    final myJid = session.account.userId;
    final reactors = reaction.reactors.toList()
      ..sort((a, b) {
        final am = a.toLowerCase() == myJid.toLowerCase();
        final bm = b.toLowerCase() == myJid.toLowerCase();
        if (am != bm) return am ? -1 : 1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    unawaited(
      showAdaptivePanel<void>(
        context: context,
        title: '${reaction.emoji}  ${l10n.reactionsTitle} (${reaction.count})',
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final reactor in reactors)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(
                    reactor.toLowerCase() == myJid.toLowerCase()
                        ? l10n.you
                        : reactor,
                  ),
                ),
              if (reaction.mine)
                ListTile(
                  leading: Icon(Icons.remove_circle_outline, color: tg.danger),
                  title: Text(
                    l10n.removeReaction,
                    style: TextStyle(color: tg.danger),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onReact(reaction.emoji);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  final VoidCallback? onReplyTap;
  final VoidCallback? onForwardTap;
  final void Function() onToggleSelected;
  final void Function(String nick) onMentionNick;
  final MemberSelection onOccupantAvatarLongPress;
  final ValueChanged<RoomRecipient>? onPrivateAvatar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showMember = showSenderChrome && isGroup && message.incoming;
    final recipient = message.privateRecipient;
    // The live nickname roster can already describe a different person. Use
    // the saved PM counterpart's initials rather than their successor's avatar.
    final member = showMember && recipient == null
        ? room?.memberIdentity(message.sender)
        : null;
    final chromeNick =
        member?.address ??
        (showMember ? recipient?.nick ?? occupantNick(message.sender) : null);
    final senderLabel = recipient == null
        ? member?.name ?? chromeNick
        : recipient.nick.isEmpty
        ? context.l10n.privateMessageUnknown
        : message.incoming
        ? context.l10n.privateMessageFrom(recipient.nick)
        : context.l10n.privateMessageTo(recipient.nick);
    final avatar = !showSenderChrome
        ? null
        : showMember
        ? member?.avatar() ??
              InitialAvatar(
                title: chromeNick ?? '',
                address: message.sender,
                radius: 18,
              )
        : _contactAvatar(ref);
    // Share sender grouping, but expose no actions or reactions for unreadable content.
    if (message.security.decryptionFailed) {
      return MessageBubble(
        text: context.l10n.unableToDecrypt,
        time: message.timestamp,
        side: message.incoming ? BubbleSide.incoming : BubbleSide.outgoing,
        senderName: senderLabel,
        senderColor: chromeNick == null ? null : nickColor(chromeNick),
        mine: !message.incoming,
        sendStatus: message.sendStatus,
        encMode: message.security,
        bubbleStyle: bubbleStyle,
        leadingAvatar: avatar,
        reserveAvatarGutter: true,
      );
    }
    // Keyed on the stored id, which is the origin-id when the sender published
    // one. Empty means the message cannot be addressed, so it is drawn without
    // chips rather than with chips nobody could add to.
    final pending =
        message.queueToken != null &&
        message.sendStatus != MessageSendStatus.sendFailed;
    final targetId = message.eventId;
    final reactions = targetId.isEmpty || recipient != null
        ? const <ReactionGroup>[]
        : ref
                  .watch(
                    reactionGroupsProvider((
                      chatKey: chatKey,
                      targetId: targetId,
                    )),
                  )
                  .value ??
              const [];
    final onWire =
        !message.incoming &&
        !message.retracted &&
        (message.sendStatus == MessageSendStatus.send ||
            message.sendStatus == MessageSendStatus.sendReceived ||
            message.sendStatus == MessageSendStatus.sendDisplayed);
    double? readFraction;
    VoidCallback? onReadRing;
    if (onWire && !isGroup) {
      readFraction = message.sendStatus == MessageSendStatus.sendDisplayed
          ? 1
          : 0;
    } else if (onWire && groupReads && recipient == null) {
      final summary = room?.readSummary(context, message.readBy);
      // Once a complete audience confirmed the message, a reconnect or a new
      // member must not undo that confirmation. Matrix uses its own summary.
      readFraction =
          message.publicRoomMessage &&
              message.sendStatus == MessageSendStatus.sendDisplayed
          ? 1
          : summary?.fraction ?? 0;
      onReadRing = summary?.showDetails;
    }
    final language = Localizations.localeOf(context).languageCode;
    final local = ref.watch(
      chatTranslationsProvider(chatKey)
          .select((controller) => controller.row(message, language)),
    );
    final caption = local.text != null && (local.manual || translation == null)
        ? BubbleTranslation(
            text: local.text!,
            engine: translationEngineLabel(context.l10n, local.engine!),
            source: context.l10n.translationSourceLocal,
          )
        : translation;
    return MessageBubble(
      text: message.isPoll ? '📊 $text' : text,
      time: message.timestamp,
      side: message.incoming ? BubbleSide.incoming : BubbleSide.outgoing,
      senderName: senderLabel,
      senderColor: chromeNick == null ? null : nickColor(chromeNick),
      readFraction: readFraction,
      onReadRing: onReadRing,
      sendStatus: message.sendStatus,
      encMode: message.security,
      reactions: reactions,
      retracted: message.retracted,
      edited: message.editedAt != null,
      mine: !message.incoming,
      selected: selected,
      highlighted: highlighted,
      selectionMode: selectionMode,
      bubbleStyle: bubbleStyle,
      message: message,
      chatKey: chatKey,
      threadIdenticon:
          showThreadFeature && message.threadId.isNotEmpty && !message.retracted
          ? ThreadIdenticon(threadId: message.threadId, size: 14)
          : null,
      replyTo: message.replyTo,
      replyBody: replyBody,
      replyAuthor: replyAuthor,
      onReplyTap: onReplyTap,
      forwardFromJid: forwardFromJid,
      forwardAuthor: forwardAuthor,
      forwardBody: forwardBody,
      onForwardTap: onForwardTap,
      mentionsMe: message.mentionsMe && recipient == null,
      highlightNicks: isGroup ? highlightNicks : const [],
      translation: caption,
      translating: local.loading && (local.manual || translation == null),
      reserveAvatarGutter: true,
      leadingAvatar: avatar,
      onAvatarTap: chromeNick == null || selectionMode
          ? null
          : recipient != null
          ? () => onPrivateAvatar?.call(recipient)
          : () => onMentionNick(chromeNick),
      onAvatarLongPress: chromeNick == null || selectionMode
          ? null
          : recipient != null
          ? (_) => onPrivateAvatar?.call(recipient)
          : (anchor) => onOccupantAvatarLongPress(anchor, chromeNick),
      onReact: recipient == null && message.queueToken == null ? onReact : null,
      onReactionLongPress: recipient == null
          ? (group) => _showReactors(context, group)
          : null,
      onSwipeReply:
          onSwipeReply == null ||
              message.retracted ||
              message.queueToken != null
          ? null
          : () => onSwipeReply!(message, _actionBody),
      // Mobile tap → context menu, long-press → multi-select. Tap toggles
      // only while already selecting; desktop keeps right-click/long-press.
      onMenu: message.retracted || pending
          ? null
          : selectionMode
          ? (message.eventId.isEmpty
                ? null
                : (_, {pointer}) => onToggleSelected())
          : (anchor, {pointer}) =>
                onMenu(_actionBody, anchor, pointer: pointer),
      onLongSelect: message.queueToken == null ? onLongSelect : null,
      onSecondaryMenu: pending || message.retracted || onSecondaryMenu == null
          ? null
          : (anchor, globalPosition) =>
                onSecondaryMenu!(_actionBody, anchor, globalPosition),
      onTap: message.isPoll && !selectionMode && !message.retracted
          ? () => openPolls(context, chatKey, focus: message.eventId)
          : message.retracted || !selectionMode || message.eventId.isEmpty
          ? null
          : onToggleSelected,
    );
  }
}

BubbleTranslation? _outgoingCaption(String? text) {
  if (text == null || text.trim().isEmpty) return null;
  return BubbleTranslation(text: text);
}

/// Self-retraction stays "you / they retracted a message". A moderator
/// retracting someone else names both people.
String _retractionLabel(
  AppLocalizations l10n, {
  required ChatMessage message,
  required bool isGroup,
  required String peerName,
  required String selfNick,
}) {
  final authorIsMe = !message.incoming;
  final author = authorIsMe
      ? ''
      : (isGroup ? (occupantNick(message.sender) ?? message.sender) : peerName);
  final moderated = message.retractedBy.isNotEmpty;
  if (!moderated) {
    return authorIsMe
        ? l10n.youRetractedMessage
        : l10n.peerRetractedMessage(author);
  }
  final actor = message.retractedBy;
  final actorIsMe = selfNick.isNotEmpty && actor == selfNick;
  final samePerson = authorIsMe ? actorIsMe : actor == author;
  final String notice;
  if (samePerson) {
    notice = actorIsMe
        ? l10n.youRetractedMessage
        : l10n.peerRetractedMessage(actor);
  } else if (actorIsMe) {
    notice = l10n.youRetractedTheirs(author);
  } else if (authorIsMe) {
    notice = l10n.peerRetractedYours(actor);
  } else {
    notice = l10n.peerRetractedTheirs(actor, author);
  }
  final reason = message.retractedReason.trim();
  if (reason.isEmpty) return notice;
  return l10n.retractionWithReason(notice, reason);
}
