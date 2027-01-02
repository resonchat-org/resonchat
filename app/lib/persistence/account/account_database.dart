// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Local persistence. Schema + queries are shared; the executor is swapped:
//   native → SQLCipher / SQLite file (`database_connection_io.dart`)
//   web    → SQLite3MultipleCiphers Wasm over OPFS / IndexedDB (`database_connection_web.dart`)

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/persistence/account/cache_dao.dart';
import 'package:resonchat/persistence/account/calls_dao.dart';
import 'package:resonchat/persistence/account/downloads_dao.dart';
import 'package:resonchat/persistence/account/drafts_dao.dart';
import 'package:resonchat/persistence/account/history_dao.dart';
import 'package:resonchat/persistence/account/media_cache_dao.dart';
import 'package:resonchat/persistence/account/metadata_dao.dart';
import 'package:resonchat/persistence/account/outbox_dao.dart';
import 'package:resonchat/persistence/account/pins_dao.dart';
import 'package:resonchat/persistence/account/stickers_dao.dart';
import 'package:resonchat/persistence/account/translations_dao.dart';
import 'package:resonchat/persistence/account/xmpp/contacts_dao.dart';
import 'package:resonchat/persistence/account/xmpp/conversations_dao.dart';
import 'package:resonchat/persistence/account/xmpp/devices_dao.dart';
import 'package:resonchat/persistence/account/xmpp/messages_dao.dart';
import 'package:resonchat/persistence/account/xmpp/rooms_dao.dart';
import 'package:resonchat/persistence/connection/database_connection.dart';
import 'package:resonchat/persistence/constants.dart';

export 'package:resonchat/persistence/account/cache_dao.dart';
export 'package:resonchat/persistence/account/calls_dao.dart';
export 'package:resonchat/persistence/account/downloads_dao.dart';
export 'package:resonchat/persistence/account/drafts_dao.dart';
export 'package:resonchat/persistence/account/history_dao.dart';
export 'package:resonchat/persistence/account/media_cache_dao.dart';
export 'package:resonchat/persistence/account/metadata_dao.dart';
export 'package:resonchat/persistence/account/outbox_dao.dart';
export 'package:resonchat/persistence/account/pins_dao.dart';
export 'package:resonchat/persistence/account/stickers_dao.dart';
export 'package:resonchat/persistence/account/translations_dao.dart';
export 'package:resonchat/persistence/account/xmpp/contacts_dao.dart';
export 'package:resonchat/persistence/account/xmpp/conversations_dao.dart';
export 'package:resonchat/persistence/account/xmpp/devices_dao.dart';
export 'package:resonchat/persistence/account/xmpp/messages_dao.dart';
export 'package:resonchat/persistence/account/xmpp/rooms_dao.dart';

part 'account_database.g.dart';
part 'lifetime.dart';
part 'schema.dart';
part 'tables/calls.dart';
part 'tables/contacts.dart';
part 'tables/conversations.dart';
part 'tables/encryption.dart';
part 'tables/messages.dart';
part 'tables/metadata.dart';
part 'tables/outgoing_jobs.dart';
part 'tables/room_events.dart';
part 'tables/stickers.dart';
part 'tables/translations.dart';

/// Stores messages, room state and protocol records for one account.
@DriftDatabase(
  tables: [
    Chats,
    Messages,
    MessageDownloads,
    RosterEntries,
    BlockedContacts,
    PinnedMessages,
    ChatTranslateSettings,
    MessageTranslations,
    PeerTransCandidates,
    PendingPeerTrans,
    SubscriptionRequests,
    RoomInvitations,
    PendingCorrections,
    Reactions,
    Meta,
    OutgoingJobs,
    CallRecords,
    RoomEvents,
    OmemoIdentities,
    Omemo2PqPins,
    StickerResources,
    StickerAlbums,
    StickerAlbumMembers,
    StickerUploads,
    StickerAliases,
  ],
)
class AccountDatabase extends _$AccountDatabase {
  AccountDatabase(super.e);

  void Function(Set<String> paths)? onMediaRemoved;
  // The account hub coalesces writes across sessions into a single sweep.
  void Function()? onCacheWrite;

  @override
  int get schemaVersion => accountSchemaVersion;

  @override
  MigrationStrategy get migration => _schema;
  late final downloadsDao = DownloadsDao(this);
  late final cacheDao = CacheDao(this);
  late final callsDao = CallsDao(this);
  late final contactsDao = ContactsDao(this);
  late final conversationsDao = ConversationsDao(this);
  late final devicesDao = DevicesDao(this);
  late final draftsDao = DraftsDao(this);
  late final historyDao = HistoryDao(this);
  late final messagesDao = MessagesDao(this);
  late final mediaCache = MediaCacheDao(this);
  late final metadataDao = MetadataDao(this);
  late final outboxDao = OutboxDao(this);
  late final pinsDao = PinsDao(this);
  late final roomsDao = RoomsDao(this);
  late final stickersDao = StickersDao(this);
  late final translationsDao = TranslationsDao(this);
}
