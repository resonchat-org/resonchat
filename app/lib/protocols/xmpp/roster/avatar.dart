// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Avatars (XEP-0084) on the pubsub avatar node, plus helpers shared with
// MUC vCard PHOTO publishing.
//
// Publish path: prepareAvatarImage → publishOwnAvatar (account) or
// VCardManager.publishPhoto (room). Fetch / cache / fallback live here too.
//
// "No avatar" must not look like "this person chose to hide their face": the
// UI draws the circle in the contact's own accent colour rather than a uniform
// grey, so an absent avatar reads as *unknown* instead of *refused*.

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/media/image.dart';
import 'package:resonchat/protocols/xmpp/roster/vcard.dart'
    show sniffImageType, decodeVCardPhoto;

/// The shared SHA-1 used for XEP-0084 item ids.
///
/// One instance rather than one per call: this runs on the chat-list path, and
/// a fresh hash context per avatar fetch is exactly the wrong shape for it.
/// (XEP-0084 specifies SHA-1 for the item id; it is an identifier here, not a
/// security decision.)
final _sha1 = Sha1();

/// One contact's avatar, as bytes plus the facts we need to cache it.
class AvatarData {
  const AvatarData({required this.bytes, required this.mimeType});

  final Uint8List bytes;
  final String mimeType;

  /// The XEP-0084 item id: the SHA-1 of the data, lowercase hex.
  ///
  /// Used as the pubsub item id, which is how a change is detected at all — a
  /// republished identical avatar produces no notification, and a changed one
  /// produces exactly one. It therefore has to be the hash of the *bytes* and
  /// not of the base64 text, whose line breaks are transport detail.
  Future<String> get hash async =>
      (await _sha1.hash(bytes)).bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();

  String get base64 => base64Encode(bytes);
}

/// Fetches [jid]'s avatar, or null when they have none or it cannot be read.
///
/// Null rather than an exception for every failure, because "we could not tell"
/// and "they have none" lead to the same UI and treating them differently would
/// mean an error state for something that is completely ordinary.
///
/// [id] is the pubsub item id, which is the SHA-1 of the avatar bytes. It has
/// to come from the *metadata* node: fetching the data node needs an item id,
/// and the only place that publishes one is the metadata.
Future<AvatarData?> fetchAvatar(
  UserAvatarManager manager,
  JID jid, {
  required String id,
  int timeoutSeconds = 8,
}) async {
  final result = await manager
      .getUserAvatarData(jid, id)
      .timeout(
        Duration(seconds: timeoutSeconds),
        // A timeout is an ordinary outcome here — peers without avatars answer
        // slowly or not at all — so it becomes the same "no avatar" the UI already
        // knows how to draw, rather than an exception on the chat-list path.
        onTimeout: () =>
            Result<AvatarError, UserAvatarData>(UnknownAvatarError()),
      );
  if (!result.isType<UserAvatarData>()) return null;
  final data = result.get<UserAvatarData>();
  try {
    final bytes = Uint8List.fromList(data.data);
    if (bytes.isEmpty) return null;
    return AvatarData(
      bytes: bytes,
      mimeType: sniffImageType(bytes) ?? 'application/octet-stream',
    );
  } catch (_) {
    // A malformed base64 payload from the other end. Showing the initial
    // letter is a fine outcome for a corrupt avatar.
    return null;
  }
}

/// The item id of [jid]'s current avatar, or null if the lookup failed.
/// An empty id means the server explicitly returned an empty list.
Future<String?> latestAvatarId(
  UserAvatarManager manager,
  JID jid, {
  int timeoutSeconds = 8,
}) async {
  final result = await manager
      .getLatestMetadata(jid)
      .timeout(
        Duration(seconds: timeoutSeconds),
        onTimeout: () =>
            Result<AvatarError, List<UserAvatarMetadata>>(UnknownAvatarError()),
      );
  if (!result.isType<List<UserAvatarMetadata>>()) return null;
  final items = result.get<List<UserAvatarMetadata>>();
  if (items.isEmpty) return '';
  // Newest first. The metadata node keeps every avatar the user ever
  // published, so taking the first entry we are given without ordering is how a
  // client ends up permanently showing somebody's 2019 haircut.
  return items.first.id;
}

/// Decode / downscale [raw] to a square PNG suitable for XEP-0084 / vCard.
///
/// Returns null when the bytes are not a decodable image.
Future<AvatarData?> prepareAvatarImage(
  Uint8List raw, {
  int maxSide = 192,
}) async {
  final bytes = await resizedPng(raw, maxSide: maxSide, square: true);
  return bytes == null ? null : AvatarData(bytes: bytes, mimeType: 'image/png');
}

/// Publishes [avatar] as our own, visible to [public] contacts.
Future<bool> publishOwnAvatar(
  UserAvatarManager manager,
  AvatarData avatar, {
  bool public = true,
}) async {
  final hash = await avatar.hash;
  final result = await manager.publishUserAvatar(avatar.base64, hash, public);
  if (!result.isType<bool>()) return false;
  // The metadata is a second publish. Skipping it does not break the avatar on
  // clients that fall back to reading the data node, but leaves this one showing
  // no size or type, which some clients use to decide whether to fetch at all.
  final meta = await manager.publishUserAvatarMetadata(
    UserAvatarMetadata(
      hash,
      avatar.bytes.length,
      0, // Width unknown; generated images are square by construction.
      0,
      avatar.mimeType,
      // No URL: the data is inline. Advertising an empty one makes some clients
      // try to fetch it and show nothing.
      '',
    ),
    public,
  );
  return meta.isType<bool>();
}

/// Whether [photoSha1] is the image XEP-0153 presence advertised.
///
/// Gajim treats an empty `<photo/>` as "no avatar" and discards a vCard whose
/// SHA-1 is not the hash on that occupant's presence. The mismatch case is
/// how a public room's own PHOTO used to be stored under `room/nick`.
bool occupantAvatarAccepted({
  required String? advertisedSha1,
  required String photoSha1,
}) {
  final advertised = advertisedSha1?.trim().toLowerCase() ?? '';
  if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(advertised)) return false;
  return advertised == photoSha1.trim().toLowerCase();
}

/// vCard-temp PHOTO for a contact or MUC occupant (XEP-0153 / Gajim).
///
/// Pass a bare JID for a contact or the room itself. Pass a full
/// `room@server/nick` for an occupant — Gajim keys participant avatars that
/// way; baring would fetch the room photo instead. Occupant bytes still have
/// to pass [occupantAvatarAccepted] before they are shown.
Future<AvatarData?> fetchVCardAvatar(
  VCardManager manager,
  JID jid, {
  void Function()? onEmpty,
}) async {
  final result = await manager.requestVCard(jid);
  if (!result.isType<VCard>()) return null;
  final binval = result.get<VCard>().photo?.binval;
  if (binval == null || binval.isEmpty) {
    onEmpty?.call();
    return null;
  }
  final photo = decodeVCardPhoto(binval);
  return photo == null
      ? null
      : AvatarData(bytes: photo.bytes, mimeType: photo.mimeType);
}
