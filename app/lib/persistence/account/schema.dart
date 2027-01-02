// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'account_database.dart';

extension _AccountSchema on AccountDatabase {
  Future<void> _createDefaultStickerAlbum() => into(stickerAlbums).insert(
    StickerAlbumsCompanion.insert(
      id: Value(defaultStickerAlbumId),
      name: defaultStickerAlbum.name,
    ),
  );

  MigrationStrategy get _schema => MigrationStrategy(
    onCreate: (m) => installSchema(this, () async {
      await m.createAll();
      await _createDefaultStickerAlbum();
      for (final table in ['matrix_state', 'matrix_events']) {
        await customStatement(
          'CREATE TABLE $table ('
          'bucket TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, '
          'PRIMARY KEY(bucket,key)) WITHOUT ROWID',
        );
      }
      await customStatement(
        'CREATE INDEX conversation_order ON chats '
        '(archived, pinned DESC, last_activity DESC, jid)',
      );
      await customStatement(
        'CREATE INDEX timeline_order ON messages '
        '(chat_jid, timestamp, id)',
      );
      await customStatement('''CREATE TABLE media_thumbnails (
        path TEXT PRIMARY KEY, bytes BLOB NOT NULL, animated INTEGER NOT NULL
      )''');
      for (final operation in ['DELETE', 'UPDATE OF path']) {
        final suffix = operation.split(' ').first;
        await customStatement('''CREATE TRIGGER forget_thumbnail_$suffix
          AFTER $operation ON message_downloads
          WHEN NOT EXISTS (SELECT 1 FROM message_downloads WHERE path=OLD.path)
          BEGIN DELETE FROM media_thumbnails WHERE path=OLD.path; END''');
      }
      await customStatement('''CREATE TABLE avatar_cache (
        key TEXT PRIMARY KEY, revision TEXT NOT NULL, bytes BLOB NOT NULL
      )''');
      await customStatement('''CREATE TRIGGER forget_sticker_resource
        AFTER DELETE ON sticker_resources BEGIN
        DELETE FROM sticker_uploads WHERE resource_id=OLD.id;
        DELETE FROM sticker_aliases WHERE resource_id=OLD.id; END''');
      await customStatement(
        'CREATE INDEX avatar_size ON avatar_cache(length(bytes))',
      );
      await customStatement('''CREATE INDEX matrix_profile_size
        ON matrix_state(length(CAST(value AS BLOB)))
        WHERE $matrixProfileFilter''');
      await customStatement('''CREATE INDEX matrix_member_size
        ON matrix_state(length(CAST(value AS BLOB)))
        WHERE $matrixMemberFilter ''');
      await customStatement('''CREATE TABLE matrix_uploads (
        room TEXT NOT NULL, token TEXT PRIMARY KEY, data BLOB NOT NULL
      )''');
      await customStatement(
        'CREATE TABLE queued_files (conversation TEXT NOT NULL, token TEXT PRIMARY KEY, data BLOB NOT NULL)',
      );
      await customStatement('''CREATE INDEX pending_order
        ON outgoing_jobs(conversation, position) WHERE scheduled_at IS NULL''');
      await customStatement(
        '''CREATE INDEX schedule_order
        ON outgoing_jobs(scheduled_at, position) WHERE scheduled_at IS NOT NULL''',
      );
      await customStatement(
        'CREATE INDEX room_event_order ON room_events(room, stamp, sequence)',
      );
      await customStatement(
        'CREATE INDEX room_event_expiry ON room_events(stamp)',
      );
      await customStatement('''CREATE INDEX call_order
        ON call_records(room, started, id)''');
      await customStatement(
        '''CREATE TRIGGER forget_queued_file
        AFTER DELETE ON outgoing_jobs WHEN OLD.has_file=1 BEGIN
        DELETE FROM queued_files WHERE conversation=OLD.conversation AND token=OLD.token; END''',
      );
      // Local history belongs to the message row, never to its untrusted wire id.
      await customStatement('''CREATE TABLE message_history (
        id INTEGER PRIMARY KEY, message_id INTEGER NOT NULL,
        kind TEXT NOT NULL, value TEXT NOT NULL, stamp INTEGER NOT NULL)''');
      // Repeated imports and read markers look up a single room message.
      await customStatement(
        'CREATE INDEX message_room_id ON messages(chat_jid, room_stanza_id)',
      );
      await customStatement(
        'CREATE INDEX message_stanza_id ON messages(chat_jid, stanza_id)',
      );
      await customStatement(
        'CREATE INDEX history_message ON message_history(message_id)',
      );
      await customStatement(
        """CREATE TRIGGER remember_edit
        AFTER UPDATE OF body, edited_at ON messages
        WHEN NEW.edited_at IS NOT NULL AND NEW.body != OLD.body
        BEGIN INSERT INTO message_history(message_id,kind,value,stamp)
        VALUES(OLD.id,'edit',OLD.body,COALESCE(OLD.edited_at,OLD.timestamp)); END""",
      );
      await customStatement(
        """CREATE TRIGGER remember_status
        AFTER UPDATE OF send_status ON messages
        WHEN NEW.send_status != OLD.send_status AND OLD.incoming=0
        BEGIN INSERT INTO message_history(message_id,kind,value,stamp)
        VALUES(OLD.id,'status',NEW.send_status,CAST(strftime('%s','now') AS INTEGER)); END""",
      );
      await customStatement(
        '''CREATE TRIGGER forget_history
        AFTER DELETE ON messages BEGIN
        DELETE FROM message_history WHERE message_id=OLD.id;
        DELETE FROM message_downloads WHERE chat=OLD.chat_jid AND event=CAST(OLD.id AS TEXT); END''',
      );
    }),
  );
}
