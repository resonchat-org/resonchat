// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Room title, description, subject, and avatar. The page owns the edit
// dialogs and pops navigation results.

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/avatar/xmpp/avatar_provider.dart';

const Object _keep = Object();

class RoomProfileUiState {
  const RoomProfileUiState({
    this.caps,
    this.loadingCaps = true,
    this.roomTitle,
    this.description,
    this.editedSubject,
    this.avatarPreview,
    this.avatarBusy = false,
  });

  final RoomSelfCapabilities? caps;
  final bool loadingCaps;
  final String? roomTitle;
  final String? description;
  final String? editedSubject;
  final Uint8List? avatarPreview;
  final bool avatarBusy;

  RoomProfileUiState copyWith({
    RoomSelfCapabilities? caps,
    bool? loadingCaps,
    Object? roomTitle = _keep,
    Object? description = _keep,
    Object? editedSubject = _keep,
    Object? avatarPreview = _keep,
    bool? avatarBusy,
  }) {
    return RoomProfileUiState(
      caps: caps ?? this.caps,
      loadingCaps: loadingCaps ?? this.loadingCaps,
      roomTitle: identical(roomTitle, _keep)
          ? this.roomTitle
          : roomTitle as String?,
      description: identical(description, _keep)
          ? this.description
          : description as String?,
      editedSubject: identical(editedSubject, _keep)
          ? this.editedSubject
          : editedSubject as String?,
      avatarPreview: identical(avatarPreview, _keep)
          ? this.avatarPreview
          : avatarPreview as Uint8List?,
      avatarBusy: avatarBusy ?? this.avatarBusy,
    );
  }
}

final roomProfileViewModelProvider = NotifierProvider.autoDispose
    .family<RoomProfileViewModel, RoomProfileUiState, String>(
      RoomProfileViewModel.new,
    );

class RoomProfileViewModel extends Notifier<RoomProfileUiState> {
  RoomProfileViewModel(this.chatKey);
  final String chatKey;

  @override
  RoomProfileUiState build() {
    Future<void>.microtask(load);
    return const RoomProfileUiState();
  }

  String get roomJid => resolveChatKey(chatKey).jid;

  Future<void> load() async {
    final session = resolveChatKey(chatKey).session;
    final xmpp = session.xmpp;
    final db = session.db;
    final cached = await db.roomDescription(roomJid);
    if (!ref.mounted) return;
    state = state.copyWith(description: cached);
    final caps = await xmpp.roomSelfCapabilities(roomJid);
    if (!ref.mounted) return;
    state = state.copyWith(caps: caps, loadingCaps: false);
    final chat = await ref.read(chatProvider(chatKey).future);
    if (!ref.mounted) return;
    final title = chat?.title.trim();
    if (title != null && title.isNotEmpty && title != roomJid) {
      state = state.copyWith(roomTitle: title);
    }
    final desc = await session.rooms.refreshDescription(
      roomJid,
      chat?.mucNick ?? '',
    );
    if (!ref.mounted) return;
    if (desc != null) ref.invalidate(chatProvider(chatKey));
    if (desc == null || state.description != cached) return;
    state = state.copyWith(description: desc.isEmpty ? null : desc);
    await db.saveRoomDescription(roomJid, desc);
  }

  Future<bool> saveRoomName(String trimmed) async {
    final xmpp = resolveChatKey(chatKey).session.xmpp;
    final ok = await xmpp.setRoomName(roomJid, trimmed);
    if (!ok) return false;
    final db = resolveChatKey(chatKey).session.db;
    await db.upsertChat(
      roomJid,
      isGroup: true,
      title: trimmed.isEmpty ? roomJid : trimmed,
    );
    if (!ref.mounted) return true;
    state = state.copyWith(roomTitle: trimmed.isEmpty ? null : trimmed);
    ref.invalidate(chatProvider(chatKey));
    return true;
  }

  Future<bool> publishAvatar(Uint8List bytes) async {
    if (state.avatarBusy) return false;
    final (:session, :jid) = resolveChatKey(chatKey);
    state = state.copyWith(avatarBusy: true, avatarPreview: bytes);
    try {
      final ok = await publishXmppAvatar(session, bytes, roomJid: jid);
      if (ok && ref.mounted) refreshAvatar(ref, session, jid);
      return ok;
    } finally {
      if (ref.mounted) {
        state = state.copyWith(avatarBusy: false, avatarPreview: null);
      }
    }
  }

  Future<bool> saveDescription(String trimmed) async {
    final ok = await resolveChatKey(chatKey).session.xmpp
        .setRoomDescription(roomJid, trimmed);
    if (!ok) return false;
    if (!ref.mounted) return true;
    state = state.copyWith(description: trimmed.isEmpty ? null : trimmed);
    await resolveChatKey(chatKey).session.db
        .saveRoomDescription(roomJid, trimmed);
    return true;
  }

  Future<void> saveSubject(String trimmed) async {
    await resolveChatKey(chatKey).session.xmpp
        .setGroupChatSubject(roomJid, trimmed);
    if (!ref.mounted) return;
    state = state.copyWith(editedSubject: trimmed);
  }
}
