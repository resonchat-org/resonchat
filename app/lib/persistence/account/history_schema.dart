// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The tables an archive may contain.
///
/// Declared in restore order: `chats` before `messages`, because
/// `messages.chat_jid` references `chats.jid` and a restore that inserts the
/// other way round fails on the foreign key at the worst possible moment. The
/// payload is written in this order, so the file reads in the order it has to be
/// applied.
enum HistoryTable {
  chats,
  messages,
  blockedContacts,
  pinnedMessages,
  subscriptionRequests,
  pendingCorrections,
  reactions,

  /// Per-chat auto-translate target language. One row, one language.
  chatTranslateSettings,

  /// Incoming XEP-0171 translations, and the local original of a replaced send.
  messageTranslations,

  /// Peer fingerprints + trust/active (public; not sealed private keys).
  omemoIdentities,
  meta;

  /// The SQLite table name, which is what the archive uses.
  ///
  /// The snake_case SQL name rather than the drift property name, so a writer
  /// can hand a row's column map straight through and a person comparing this
  /// file against the schema is looking at the same strings the schema uses.
  String get tableName => switch (this) {
    chats => 'chats',
    messages => 'messages',
    blockedContacts => 'blocked_contacts',
    pinnedMessages => 'pinned_messages',
    subscriptionRequests => 'subscription_requests',
    pendingCorrections => 'pending_corrections',
    reactions => 'reactions',
    chatTranslateSettings => 'chat_translate_settings',
    messageTranslations => 'message_translations',
    omemoIdentities => 'omemo_identities',
    meta => 'meta',
  };
}

/// What a cell holds. Four kinds, because the schema has four kinds.
enum HistoryColumnKind { text, integer, flag, stamp }

/// One allow-listed column, with the type the archive stores it as.
final class HistoryColumn {
  const HistoryColumn(this.name, this.kind, {this.nullable = false});

  /// The SQLite column name.
  final String name;
  final HistoryColumnKind kind;

  /// True when the column may hold SQL NULL.
  ///
  /// Recorded rather than inferred from the value, because "the value is null"
  /// and "this column can be null" are different questions and only the second
  /// one is a decision this file is allowed to make on the schema's behalf.
  final bool nullable;
}

/// One table's place in the allow-list: its columns, and how they are typed.
final class HistoryTableSpec {
  const HistoryTableSpec(
    this.table,
    this.columns, {
    this.metaKeyPrefixes = const [],
  });

  final HistoryTable table;
  final List<HistoryColumn> columns;

  /// For `meta` only: the key prefixes this archive may carry.
  final List<String> metaKeyPrefixes;

  HistoryColumn? column(String name) {
    for (final column in columns) {
      if (column.name == name) return column;
    }
    return null;
  }

  bool allowsMetaKey(String key) => metaKeyPrefixes.any(key.startsWith);
}

/// Everything an archive may contain, as data.
///
/// Allow-list, not deny-list.
///
/// A deny-list has to be updated every time a table is added, and the day
/// somebody forgets is the day the identity keys silently start appearing in a
/// file the user emails to themselves. An allow-list fails closed: a new table
/// is excluded until somebody decides to include it, which is the correct
/// default for anything that can decrypt a year of messages.
///
/// Read `rowRejection` as the only way in. It is written per row and per
/// column, which means a column can only enter an archive by being spelled out
/// here first — including a column of a table that is already listed, and
/// including a key inside `meta`.
const Map<HistoryTable, HistoryTableSpec> kHistoryTables = {
  HistoryTable.chats: HistoryTableSpec(HistoryTable.chats, [
    HistoryColumn('jid', HistoryColumnKind.text),
    HistoryColumn('title', HistoryColumnKind.text),
    HistoryColumn('last_activity', HistoryColumnKind.stamp),
    HistoryColumn('appearance', HistoryColumnKind.text),
    HistoryColumn('pinned', HistoryColumnKind.flag),
    HistoryColumn('muted', HistoryColumnKind.flag),
    HistoryColumn('always_notify', HistoryColumnKind.flag),
    HistoryColumn('notify_except', HistoryColumnKind.text),
    HistoryColumn('archived', HistoryColumnKind.flag),
    HistoryColumn('unread_count', HistoryColumnKind.integer),
    HistoryColumn('unread_mentions', HistoryColumnKind.integer),
    HistoryColumn('last_read_at', HistoryColumnKind.stamp),
    HistoryColumn('track_override', HistoryColumnKind.text),
    HistoryColumn('is_group', HistoryColumnKind.flag),
    HistoryColumn('muc_nick', HistoryColumnKind.text),
    HistoryColumn('muc_private_non_anonymous', HistoryColumnKind.flag),
    HistoryColumn('local_nickname', HistoryColumnKind.text),
  ]),
  // `id` is deliberately absent. It is a storage artefact of the device the
  // history payload came from: nothing in this schema references a message by row id —
  // reactions and corrections key on the origin-id, pins on the stanza id — so
  // carrying it forward restores nothing, and on a device that already holds
  // any of these messages it collides.
  HistoryTable.messages: HistoryTableSpec(HistoryTable.messages, [
    HistoryColumn('chat_jid', HistoryColumnKind.text),
    HistoryColumn('sender', HistoryColumnKind.text),
    HistoryColumn('stanza_id', HistoryColumnKind.text),
    HistoryColumn('room_stanza_id', HistoryColumnKind.text),
    HistoryColumn('body', HistoryColumnKind.text),
    HistoryColumn('timestamp', HistoryColumnKind.stamp),
    HistoryColumn('enc_mode', HistoryColumnKind.text),
    HistoryColumn('incoming', HistoryColumnKind.flag),
    HistoryColumn('read_by', HistoryColumnKind.text),
    HistoryColumn('send_status', HistoryColumnKind.integer),
    HistoryColumn('markable', HistoryColumnKind.flag),
    HistoryColumn('is_carbon', HistoryColumnKind.flag),
    HistoryColumn('delivery_error', HistoryColumnKind.text),
    HistoryColumn('retracted', HistoryColumnKind.flag),
    HistoryColumn('retracted_at', HistoryColumnKind.stamp, nullable: true),
    HistoryColumn('retracted_by', HistoryColumnKind.text),
    HistoryColumn('retracted_reason', HistoryColumnKind.text),
    HistoryColumn('reply_to', HistoryColumnKind.text),
    HistoryColumn('reply_body', HistoryColumnKind.text),
    HistoryColumn('reply_author', HistoryColumnKind.text),
    HistoryColumn('thread_id', HistoryColumnKind.text),
    HistoryColumn('thread_parent', HistoryColumnKind.text),
    HistoryColumn('forward_from_jid', HistoryColumnKind.text),
    HistoryColumn('forward_author', HistoryColumnKind.text),
    HistoryColumn('forward_body', HistoryColumnKind.text),
    HistoryColumn('forward_origin_id', HistoryColumnKind.text),
    HistoryColumn('forward_stamp', HistoryColumnKind.stamp, nullable: true),
    HistoryColumn('edited_at', HistoryColumnKind.stamp, nullable: true),
    HistoryColumn('media_url', HistoryColumnKind.text),
    HistoryColumn('media_mime', HistoryColumnKind.text),
    HistoryColumn('media_name', HistoryColumnKind.text),
    HistoryColumn('mentions_me', HistoryColumnKind.flag),
    // local_path is device-local and deliberately omitted from history payloads.
  ]),
  HistoryTable.blockedContacts: HistoryTableSpec(HistoryTable.blockedContacts, [
    HistoryColumn('jid', HistoryColumnKind.text),
    HistoryColumn('blocked_at', HistoryColumnKind.stamp),
  ]),
  HistoryTable.pinnedMessages: HistoryTableSpec(HistoryTable.pinnedMessages, [
    HistoryColumn('chat_jid', HistoryColumnKind.text),
    HistoryColumn('stanza_id', HistoryColumnKind.text),
    HistoryColumn('pinned_at', HistoryColumnKind.stamp),
    HistoryColumn('sequence', HistoryColumnKind.integer),
  ]),
  HistoryTable.subscriptionRequests: HistoryTableSpec(
    HistoryTable.subscriptionRequests,
    [
      HistoryColumn('jid', HistoryColumnKind.text),
      HistoryColumn('outgoing', HistoryColumnKind.flag),
      HistoryColumn('asked_at', HistoryColumnKind.stamp),
    ],
  ),
  HistoryTable.pendingCorrections: HistoryTableSpec(
    HistoryTable.pendingCorrections,
    [
      HistoryColumn('chat_jid', HistoryColumnKind.text),
      HistoryColumn('target_id', HistoryColumnKind.text),
      HistoryColumn('body', HistoryColumnKind.text),
      HistoryColumn('enc_mode', HistoryColumnKind.text),
      HistoryColumn('corrected_at', HistoryColumnKind.stamp),
    ],
  ),
  HistoryTable.reactions: HistoryTableSpec(HistoryTable.reactions, [
    HistoryColumn('chat_jid', HistoryColumnKind.text),
    HistoryColumn('target_id', HistoryColumnKind.text),
    HistoryColumn('emoji', HistoryColumnKind.text),
    HistoryColumn('reactor', HistoryColumnKind.text),
    HistoryColumn('reacted_at', HistoryColumnKind.stamp),
  ]),
  HistoryTable.chatTranslateSettings: HistoryTableSpec(
    HistoryTable.chatTranslateSettings,
    [
      HistoryColumn('chat_jid', HistoryColumnKind.text),
      HistoryColumn('lang', HistoryColumnKind.text),
    ],
  ),
  HistoryTable.messageTranslations: HistoryTableSpec(
    HistoryTable.messageTranslations,
    [
      HistoryColumn('chat_jid', HistoryColumnKind.text),
      HistoryColumn('stanza_id', HistoryColumnKind.text),
      HistoryColumn('lang', HistoryColumnKind.text),
      HistoryColumn('body', HistoryColumnKind.text),
      HistoryColumn('source_lang', HistoryColumnKind.text),
      HistoryColumn('engine', HistoryColumnKind.text),
      HistoryColumn('by', HistoryColumnKind.text),
    ],
  ),
  // Public fingerprints and local trust/active decisions — not sealed private
  // keys. Restoring them keeps verification state across reinstalls the way
  // monocles keeps the identities table with the account DB.
  HistoryTable.omemoIdentities: HistoryTableSpec(HistoryTable.omemoIdentities, [
    HistoryColumn('bare_jid', HistoryColumnKind.text),
    HistoryColumn('fingerprint', HistoryColumnKind.text),
    HistoryColumn('device_id', HistoryColumnKind.integer),
    HistoryColumn('omemo2', HistoryColumnKind.flag),
    HistoryColumn('trust', HistoryColumnKind.text),
    HistoryColumn('active', HistoryColumnKind.flag),
    HistoryColumn('last_activation', HistoryColumnKind.integer),
  ]),
  // meta is the one table that cannot be dumped whole, because it is a
  // key/value bag and not a shape. `OmemoDeviceStore` saves the sealed identity
  // key to "a meta-style row", so copying this table wholesale copies the key
  // with it — and that row's name is an ordinary string in somebody else's
  // code, which no type system can stop. Hence a key allow-list.
  //
  // pm: keeps the original room occupant for edits and retries after restore.
  // Drafts and the plaintext acknowledgement are included: both are local
  // decisions about the user's own words, both are lost in a reinstall, and
  // neither is a secret anybody else can use. `omemo_published_ids` /
  // `omemo2_published_ids` are excluded for a second reason — they record
  // which ids on our own published device lists are superseded builds of
  // *this* installation, so restoring them onto another device has us
  // pruning the live device out of our own list.
  HistoryTable.meta: HistoryTableSpec(
    HistoryTable.meta,
    [
      HistoryColumn('key', HistoryColumnKind.text),
      HistoryColumn('value', HistoryColumnKind.text),
    ],
    metaKeyPrefixes: ['draft:', 'plaintext_ack:', 'read_topic:', 'pm:'],
  ),
};

/// The spec for [table], or a loud failure if somebody added a table to the
/// enum and never decided whether it may be backed up.
///
/// Not a silent skip. The whole value of an allow-list is that forgetting is
/// visible; a table silently missing from every archive looks exactly like a
/// table with no rows, and the user finds out when the messages are gone.
HistoryTableSpec historySpecOf(HistoryTable table) {
  final spec = kHistoryTables[table];
  if (spec == null) {
    throw StateError('table ${table.tableName} has no history payload spec');
  }
  return spec;
}
