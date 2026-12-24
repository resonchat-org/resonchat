// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The table payload never carries device secrets. Opt-in identity snapshots
// are handled separately inside the authenticated migration envelope.

import 'dart:convert';
import 'dart:typed_data';

import 'package:resonchat/persistence/constants.dart';

/// Sealed material cannot be serialized as an ordinary table cell.
final class Secret {
  const Secret(this.bytes);

  final List<int> bytes;

  /// Redacted, so that a crash report or a debugPrint cannot turn a diagnostic
  /// into a key dump. The default `Instance of 'Secret'` would also have been
  /// safe; this exists because a leak through here would be
  /// indistinguishable, from the outside, from the leak the rest of this file
  /// prevents.
  @override
  String toString() => 'Secret(redacted, ${bytes.length} bytes)';
}

/// One cell of a history payload.
///
/// Sealed, with every member declared below, and that is the whole mechanism.
/// A sealed class's subtypes are confined to its own library, so there is no
/// `class KeyValue extends HistoryValue` written later by somebody who did not
/// read this comment — the archive's value domain is closed at compile time,
/// not by a list somebody has to remember to update.
///
/// Deliberately no factory taking `Object?`. A generic constructor is where a
/// guarantee like this normally leaks: `HistoryValue.of(anything)` looks
/// harmless and re-opens the door for every caller at once. [cellFromJson] is
/// the only function here that accepts an untyped value, and it exists because
/// the restore path starts from bytes that came from outside the app.
sealed class HistoryValue {
  /// Const so the four scalar leaves stay value types.
  ///
  /// Not decoration: `encodeHistory` walks a tree of these and a `HistoryValue`
  /// that could not be held in a `const` context would not fit in a
  /// `switch` expression over a literal list — which is the shape the decoder
  /// uses, because the decoder is the untrusted direction.
  const HistoryValue();
}

/// Text: message bodies, JIDs, stanza and origin ids, emoji.
///
/// `null` is not a member of this class and never will be. A SQL NULL is
/// carried as an absent entry in the row map, and the difference matters: a
/// column that is `NULL` says "this did not happen", while a column that is
/// missing from the row says "nobody recorded it", and a restore that cannot
/// tell those apart is a restore that invents history.
final class HistoryText extends HistoryValue {
  const HistoryText(this.value);
  final String value;
}

/// An integer: unread counts, pin order.
///
/// No double, and that is not an oversight. Nothing in this schema is a real
/// number, and JSON numbers are the one part of a payload a re-encode can
/// render differently from the bytes on disk. Leaving them out removes the
/// only way "the archive decoded but the checksum disagreed" could ever come
/// from something other than real damage.
final class HistoryNumber extends HistoryValue {
  const HistoryNumber(this.value);
  final int value;
}

/// A boolean.
final class HistoryFlag extends HistoryValue {
  const HistoryFlag(this.value);
  final bool value;
}

/// A timestamp.
///
/// ISO-8601 in UTC with fixed width, never epoch millis. The archive is a text
/// file a user may open in a text editor in five years, and
/// `2026-10-03T09:14:00.000Z` answers "when was this" without a converter. UTC
/// and fixed width because the manifest's date range is compared as text: mixed
/// offsets would sort wrongly, and the "newest message" would be the wrong one.
final class HistoryStamp extends HistoryValue {
  const HistoryStamp(this.value);
  final DateTime value;
}

/// `value.cell` — the literal door into a row.
///
/// One extension per type rather than one on `Object?`, and that is the whole
/// point. A single `Object?` extension is the ergonomic choice, and it is
/// exactly the hole this file is about: `secret.cell` would have to decide what
/// a [Secret] is, and the only answer available at runtime is "some bytes".
/// Split by type, there is no expression that turns a [Secret] into a
/// [HistoryValue] at all.
extension HistoryTextCells on String {
  HistoryValue get cell => HistoryText(this);
}

extension HistoryNumberCells on int {
  HistoryValue get cell => HistoryNumber(this);
}

extension HistoryFlagCells on bool {
  HistoryValue get cell => HistoryFlag(this);
}

extension HistoryStampCells on DateTime {
  HistoryValue get cell => HistoryStamp(toUtc());
}

/// `nullable.cellOrNull` for a column that may hold SQL NULL.
extension HistoryNullableStampCells on DateTime? {
  HistoryValue? get cellOrNull {
    final value = this;
    return value == null ? null : HistoryStamp(value.toUtc());
  }
}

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
/// Read [rowRejection] as the only way in. It is written per row and per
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

/// Why a table or column was refused.
///
/// Names only, never values: a refusal ends up in a log line, and a log is the
/// last place a message body — or a key — should end up.
enum HistoryRejectionKind {
  unknownTable,
  unknownColumn,
  missingColumn,
  wrongType,
  unknownMetaKey,
  secretMaterial,
  manifestMismatch,
  malformedPayload,
}

/// Raised when something outside the allow-list reaches the archive.
///
/// An exception rather than a return value because every caller of the encoder
/// has to deal with it, and a function that can return either an archive or a
/// refusal is a function whose refusal somebody will forget to check.
final class HistoryRejected implements Exception {
  const HistoryRejected(this.kind, {this.table, this.column, this.detail});

  final HistoryRejectionKind kind;
  final String? table;
  final String? column;
  final String? detail;

  String get problem => switch (kind) {
    HistoryRejectionKind.unknownTable =>
      'table "$table" is not on the history payload allow-list',
    HistoryRejectionKind.unknownColumn =>
      'column "$column" is not on the allow-list for table "$table"',
    HistoryRejectionKind.missingColumn =>
      'a "$table" row is missing column "$column"',
    HistoryRejectionKind.wrongType =>
      'column "$column" of "$table" holds the wrong kind of value'
          '${detail == null ? '' : ' ($detail)'}',
    HistoryRejectionKind.unknownMetaKey =>
      'meta key "$column" is not on the allow-list',
    HistoryRejectionKind.secretMaterial =>
      'refused: key material cannot be encoded into a history payload',
    HistoryRejectionKind.manifestMismatch =>
      'the manifest does not describe the rows it ships with'
          '${detail == null ? '' : ' ($detail)'}',
    HistoryRejectionKind.malformedPayload =>
      'invalid history payload structure'
          '${detail == null ? '' : ' ($detail)'}',
  };

  @override
  String toString() => 'HistoryRejected($kind: $problem)';
}

/// Why [row] may not be written, or null when it is fine.
///
/// Public and row-at-a-time because the writer that eventually feeds this will
/// stream rows into a document rather than hold a whole archive in memory, and
/// a stream cannot take the file back once it has emitted a row. Validation has
/// to be callable *before* a row is written, not only as a pass over the
/// finished archive: a check that runs after the bytes are gone is not a check.
HistoryRejected? rowRejection(HistoryTable table, HistoryRow row) {
  final spec = historySpecOf(table);
  for (final key in row.keys) {
    if (spec.column(key) == null) {
      return HistoryRejected(
        HistoryRejectionKind.unknownColumn,
        table: spec.table.tableName,
        column: key,
      );
    }
  }
  for (final column in spec.columns) {
    if (!row.containsKey(column.name)) {
      return HistoryRejected(
        HistoryRejectionKind.missingColumn,
        table: spec.table.tableName,
        column: column.name,
      );
    }
    final cell = row[column.name];
    if (cell == null) {
      if (!column.nullable) {
        return HistoryRejected(
          HistoryRejectionKind.wrongType,
          table: spec.table.tableName,
          column: column.name,
          detail: 'null in a column that is never null',
        );
      }
      continue;
    }
    if (_kindOf(cell) != column.kind) {
      return HistoryRejected(
        HistoryRejectionKind.wrongType,
        table: spec.table.tableName,
        column: column.name,
        detail: 'stored as ${cell.runtimeType}',
      );
    }
    // The key column only. Testing the value against the prefix allow-list as
    // well would reject every draft that does not begin with "draft:", which is
    // most of them.
    if (table == HistoryTable.meta &&
        column.name == 'key' &&
        cell is HistoryText &&
        !spec.allowsMetaKey(cell.value)) {
      return HistoryRejected(
        HistoryRejectionKind.unknownMetaKey,
        table: spec.table.tableName,
        column: cell.value,
      );
    }
  }
  return null;
}

/// The kind [value] is stored as.
///
/// No `default` arm, and that is deliberate: adding a sixth [HistoryValue] is a
/// compile error here rather than a column that silently stops being written
/// and an archive that quietly loses data on the way out.
HistoryColumnKind _kindOf(HistoryValue value) => switch (value) {
  HistoryText() => HistoryColumnKind.text,
  HistoryNumber() => HistoryColumnKind.integer,
  HistoryFlag() => HistoryColumnKind.flag,
  HistoryStamp() => HistoryColumnKind.stamp,
};

/// The cell [json] represents, for [column].
///
/// The only function in this file that takes an untyped value, because the
/// restore path starts from bytes that arrived from outside the app. The column
/// decides the type, not the JSON: that is what makes an integer in a text
/// column a defect instead of something to coerce, and it is why a timestamp
/// survives the round trip without a second marker field.
///
/// Throws [HistoryRejected].
HistoryValue? cellFromJson(HistoryColumn column, Object? json) {
  // Named rather than folded into [HistoryRejectionKind.wrongType] so the log
  // says *key material* and not the type of the thing that was refused. This
  // cannot be reached by a decoded archive — no JSON decodes to [Secret] — so
  // the only way here is code doing it on purpose. It is the braces to the
  // sealed type's belt, and it exists because the alternative is relying on
  // nobody ever writing the line.
  if (json is Secret) {
    throw const HistoryRejected(HistoryRejectionKind.secretMaterial);
  }
  if (json == null) {
    if (!column.nullable) {
      throw HistoryRejected(
        HistoryRejectionKind.wrongType,
        column: column.name,
        detail: 'null in a column that is never null',
      );
    }
    return null;
  }
  return switch (column.kind) {
    HistoryColumnKind.text => HistoryText(_jsonString(column, json)),
    HistoryColumnKind.integer => HistoryNumber(_jsonInt(column, json)),
    HistoryColumnKind.flag => HistoryFlag(_jsonBool(column, json)),
    HistoryColumnKind.stamp => HistoryStamp(_jsonStamp(column, json)),
  };
}

String _jsonString(HistoryColumn column, Object? json) {
  if (json is String) return json;
  throw HistoryRejected(
    HistoryRejectionKind.wrongType,
    column: column.name,
    detail: 'expected text, found ${json.runtimeType}',
  );
}

int _jsonInt(HistoryColumn column, Object? json) {
  if (json is int) return json;
  throw HistoryRejected(
    HistoryRejectionKind.wrongType,
    column: column.name,
    detail: 'expected an integer, found ${json.runtimeType}',
  );
}

bool _jsonBool(HistoryColumn column, Object? json) {
  if (json is bool) return json;
  throw HistoryRejected(
    HistoryRejectionKind.wrongType,
    column: column.name,
    detail: 'expected a boolean, found ${json.runtimeType}',
  );
}

DateTime _jsonStamp(HistoryColumn column, Object? json) {
  final text = _jsonString(column, json);
  final parsed = DateTime.tryParse(text);
  if (parsed == null) {
    throw HistoryRejected(
      HistoryRejectionKind.wrongType,
      column: column.name,
      detail: 'not an ISO-8601 timestamp',
    );
  }
  return parsed.toUtc();
}

/// CRC-32 of [bytes], as eight lowercase hex digits.
///
/// An integrity check, not a security control, and it must not be read as one.
/// It answers exactly one question: were these the bytes that were written.
/// An archive is plaintext and holds no key material, so anybody who can forge
/// a checksum can also read and edit the payload it covers — there is nothing
/// here for a checksum to protect. What it does buy is the question users
/// actually ask about a file that has been through cloud storage and a
/// downgrade: "is this the same archive, or did something happen to it?".
///
/// Deliberately not SHA-256. The archive is not authenticated, so the only
/// thing a hash buys over a checksum is a false sense of having checked, and
/// [Secret] — whose integrity *is* a security property, and is checked by
/// AES-GCM's tag — must never look like something this file also handles.
///
/// CRC-32 rather than something home-grown because the published check value
/// (`123456789` → `cbf43926`) is pinned by the test, so an implementation that
/// drifts fails loudly instead of reporting corruption that did not happen.
/// Upgrading this is a format version bump, not an edit.
String crc32Hex(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc = (crc >> 8) ^ _crcTable[(crc ^ byte) & 0xFF];
  }
  return (crc ^ 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
}

final List<int> _crcTable = List<int>.generate(256, (index) {
  var value = index;
  for (var bit = 0; bit < 8; bit++) {
    value = (value & 1) != 0 ? 0xEDB88320 ^ (value >> 1) : value >> 1;
  }
  return value;
});

/// One row: column name to cell.
///
/// A nullable cell is an entry whose value is null. An absent entry is not a
/// NULL, it is a malformed row, and [rowRejection] says so — see [HistoryText]
/// for why the two have to stay apart.
typedef HistoryRow = Map<String, HistoryValue?>;

/// What an archive contains, in numbers, so a restore can show the user what
/// they are about to overwrite before they overwrite it.
///
/// The counts are total: every allow-listed table appears, zero included. A
/// restore preview that omits a table it happens to hold nothing for reads as
/// "this archive has no drafts" versus "this archive says nothing about
/// drafts", and the second is the one where a user's unsent message quietly
/// fails to come back.
final class HistoryManifest {
  const HistoryManifest({
    required this.counts,
    required this.oldest,
    required this.newest,
    required this.accountJid,
  });

  /// Counted from the rows themselves, never from what the caller believes it
  /// wrote.
  factory HistoryManifest.of(
    Map<HistoryTable, List<HistoryRow>> tables, {
    required String accountJid,
  }) {
    final counts = <HistoryTable, int>{
      for (final table in HistoryTable.values)
        table: tables[table]?.length ?? 0,
    };
    DateTime? oldest;
    DateTime? newest;
    for (final row in tables[HistoryTable.messages] ?? const <HistoryRow>[]) {
      final cell = row['timestamp'];
      if (cell is! HistoryStamp) continue;
      if (oldest == null || cell.value.isBefore(oldest)) oldest = cell.value;
      if (newest == null || cell.value.isAfter(newest)) newest = cell.value;
    }
    return HistoryManifest(
      counts: counts,
      oldest: oldest,
      newest: newest,
      accountJid: accountJid,
    );
  }

  final Map<HistoryTable, int> counts;

  /// Oldest message timestamp, or null when there are no messages.
  ///
  /// Null rather than "now", and null rather than an error: a history payload of an
  /// empty account is a thing a user does on purpose (a new phone before the
  /// archive has arrived, a wipe they meant to do), and it has to restore as
  /// cleanly as a full one.
  final DateTime? oldest;
  final DateTime? newest;

  /// The account the archive was made on.
  ///
  /// Shown before a restore overwrites something. An archive that cannot name
  /// its account is labelled unknown rather than being attributed to whoever
  /// happens to open it — restoring somebody else's history over your own
  /// because the file forgot to say whose it was is the failure this field
  /// exists to make visible.
  final String accountJid;

  int countOf(HistoryTable table) => counts[table] ?? 0;

  int get chatCount => countOf(HistoryTable.chats);

  int get messageCount => countOf(HistoryTable.messages);

  bool get isEmpty => HistoryTable.values.every((table) => countOf(table) == 0);

  /// Whether this manifest describes [other].
  ///
  /// Compared against a manifest rebuilt from the rows on every read, so the
  /// numbers the user is shown before a restore are the numbers the rows
  /// actually have. A manifest that disagrees with its own payload is a file
  /// that has been assembled by something other than [encodeHistory].
  bool sameAs(HistoryManifest other) {
    for (final table in HistoryTable.values) {
      if (countOf(table) != other.countOf(table)) return false;
    }
    return _sameInstant(oldest, other.oldest) &&
        _sameInstant(newest, other.newest);
  }

  Map<String, Object?> toJson() => {
    'counts': {
      for (final table in HistoryTable.values) table.tableName: countOf(table),
    },
    'oldest': oldest?.toUtc().toIso8601String(),
    'newest': newest?.toUtc().toIso8601String(),
    'accountJid': accountJid,
  };
}

/// `DateTime` equality also compares the time zone, so two descriptions of the
/// same instant in different zones would otherwise look like a mismatch and
/// every archive written on a device that was not set to UTC would be refused.
bool _sameInstant(DateTime? left, DateTime? right) => left == null
    ? right == null
    : right != null && left.toUtc() == right.toUtc();

/// A history payload that has been read, checked and validated.
///
/// Only the validated payload reader can build one,
/// which is the point: there is no way to obtain an archive that has not been
/// through the allow-list.
final class HistoryArchive {
  HistoryArchive._({
    required this.tables,
    required this.manifest,
    required this.createdAt,
    required this.appVersion,
    required this.schemaVersion,
    required this.formatVersion,
  });

  final Map<HistoryTable, List<HistoryRow>> tables;
  final HistoryManifest manifest;
  final DateTime createdAt;

  /// The app that wrote the archive. For diagnostics only: what a restore has
  /// to understand is [formatVersion], and reading a file's contents by what
  /// version string it happens to carry is how a restore ends up guessing.
  final String appVersion;

  /// The account schema required to restore this archive.
  final int schemaVersion;

  /// The format version in the file.
  final int formatVersion;

  List<HistoryRow> rowsOf(HistoryTable table) =>
      tables[table] ?? const <HistoryRow>[];

  /// The cell at [row]/[column], or null when the column holds SQL NULL.
  ///
  /// Null means "the value is null", never "the column is absent": every row
  /// that came through the validator has every allow-listed column, so the
  /// restore path can insert a row without first working out what shape it is
  /// looking at.
  HistoryValue? cell(HistoryTable table, int row, String column) =>
      rowsOf(table)[row][column];
}

/// Marker inside the encrypted migration file, first in the history header.
///
/// The marker is checked as a *prefix of the raw header* rather than as a
/// parsed field, because a header cut in half does not parse and "this is one
/// of ours, but incomplete" is the one answer that sends the user to the right
/// place. Being first is what makes the prefix check meaningful.
const String kHistoryMagic = 'resonchat.backup';

/// The format version this build writes and reads.
const int kHistoryFormatVersion = 1;

// The version is checked before the contents and never guessed at: a file this
// build reads as v1 when it was written as v2 restores with data missing, and
// missing data does not announce itself.

/// Writes an archive.
///
/// Throws [HistoryRejected] — every row is checked against the allow-list
/// before a single byte is produced, so there is no output to clean up if a
/// later row is the one that should not have been there. That ordering is not
/// tidiness: a writer that emits rows as it reads them has already put them on
/// a document the user is about to keep.
///
/// Tables left out are written as empty rather than refused. "There is nothing
/// in this table" is the answer a history payload gives for a table it was not asked
/// about, and refusing it would make an empty archive impossible to make.
///
/// Apart from [createdAt] the output is a pure function of the rows and the
/// header arguments, so two history payloads of the same state differ only in the
/// timestamp — which is what makes "is this the same archive as yesterday's?"
/// a question with an answer.
String encodeHistory({
  required Map<HistoryTable, List<HistoryRow>> tables,
  required String appVersion,
  required String accountJid,
  DateTime? createdAt,
}) {
  final tableJson = <String, Object?>{};
  for (final spec in kHistoryTables.values) {
    final encoded = <Map<String, Object?>>[];
    for (final row in tables[spec.table] ?? const <HistoryRow>[]) {
      final rejection = rowRejection(spec.table, row);
      if (rejection != null) throw rejection;
      encoded.add(_rowJson(spec, row));
    }
    tableJson[spec.table.tableName] = encoded;
  }
  final payload = <String, Object?>{
    'tables': tableJson,
    'manifest': HistoryManifest.of(tables, accountJid: accountJid).toJson(),
  };
  final payloadBytes = utf8.encode(jsonEncode(payload));
  final header = <String, Object?>{
    'magic': kHistoryMagic,
    'formatVersion': kHistoryFormatVersion,
    'createdAt': (createdAt ?? DateTime.now()).toUtc().toIso8601String(),
    'appVersion': appVersion,
    'schemaVersion': migrationSchemaVersion,
    // The payload is a separate document rather than a field of the header for
    // one reason: the checksum has to cover the payload's bytes *as they sit in
    // the file*. Hashing a re-encoding of the parsed object is only equivalent
    // while every writer agrees about escaping — and a future build, on a
    // different platform, escaping a non-ASCII message body differently would
    // then report every archive ever written as corrupt. A declared byte length
    // after a newline is what makes the covered region exact rather than
    // reconstructed.
    'payloadLength': payloadBytes.length,
    'checksum': 'crc32:${crc32Hex(payloadBytes)}',
  };
  return '${jsonEncode(header)}\n${jsonEncode(payload)}';
}

/// [encodeHistory] as the bytes to hand to a document stream.
Uint8List encodeHistoryBytes({
  required Map<HistoryTable, List<HistoryRow>> tables,
  required String appVersion,
  required String accountJid,
  DateTime? createdAt,
}) => Uint8List.fromList(
  utf8.encode(
    encodeHistory(
      tables: tables,
      appVersion: appVersion,
      accountJid: accountJid,
      createdAt: createdAt,
    ),
  ),
);

/// Reads an archive from bytes, the way a document picker hands them over.
///
/// The door the file layer uses, so that a file which is not UTF-8 — some other
/// app's document, a truncated sync — is a reportable outcome rather than an
/// exception thrown out of a restore button.
HistoryOutcome decodeHistory(List<int> bytes) {
  try {
    return decodeHistoryText(utf8.decode(bytes));
  } on FormatException {
    return HistoryTruncated(
      byteLength: bytes.length,
      detail: 'not valid UTF-8',
    );
  }
}

/// Reads an archive, naming every way it can fail.
///
/// A history payload the app refuses to read is indistinguishable from data loss to the
/// user: they picked a file that used to work, and either answer leaves them
/// with no history. So the failures are separated by what the user can do about
/// them rather than by which exception happened to be thrown:
///
///   * wrong magic — not one of ours; pick the right file.
///   * truncated — the copy did not finish; make the history payload again.
///   * checksum mismatch — complete but different; the file is not what it
///     claims to be, and an install step or a hand-edit both look like this.
///   * unknown version — intact, and this build does not read it; install the
///     app that wrote it.
///   * refused content — intact, and something in it may not be restored.
///
/// The last two are the ones that must never be collapsed into "corrupt": one
/// means the app is behind, the other means the app is doing its job, and
/// telling a user their archive is corrupt because it was written by a newer
/// version is how a working file gets thrown away.
HistoryOutcome decodeHistoryText(String text) {
  final split = text.indexOf('\n');
  final headerText = split < 0 ? text : text.substring(0, split);
  final payloadText = split < 0 ? '' : text.substring(split + 1);
  final total = utf8.encode(text).length;

  if (!headerText.startsWith(_markerPrefix)) {
    return HistoryInvalidMarker(found: _head(headerText));
  }

  Object? header;
  try {
    header = jsonDecode(headerText);
  } on FormatException {
    return HistoryTruncated(byteLength: total, detail: 'the header is cut off');
  }
  if (header is! Map<String, Object?>) {
    return HistoryTruncated(
      byteLength: total,
      detail: 'the header is not an object',
    );
  }

  final formatVersion = header['formatVersion'];
  final payloadLength = header['payloadLength'];
  final checksum = header['checksum'];
  final createdAt = header['createdAt'];
  final appVersion = header['appVersion'];
  final schemaVersion = header['schemaVersion'];
  if (formatVersion is! int ||
      payloadLength is! int ||
      checksum is! String ||
      createdAt is! String ||
      appVersion is! String ||
      schemaVersion is! int) {
    return HistoryTruncated(
      byteLength: total,
      detail: 'the header is missing a field',
    );
  }
  final when = DateTime.tryParse(createdAt);
  if (when == null) {
    return HistoryTruncated(
      byteLength: total,
      detail: 'createdAt is not a timestamp',
    );
  }

  // Length before checksum before contents. The order is the whole difference
  // between "the copy was interrupted" and "this file was altered", and both
  // orderings are guesses somebody already made and got wrong: a header field
  // is exactly what a damaged file gets wrong, so a version check first would
  // answer "made by a newer app" for a half-written file and send the user to
  // install an update that cannot help.
  final payloadStart = utf8
      .encode(text.substring(0, split < 0 ? 0 : split + 1))
      .length;
  final declaredTotal = payloadStart + payloadLength;
  if (total < declaredTotal) {
    return HistoryTruncated(
      byteLength: total,
      detail: 'the payload stops ${declaredTotal - total} bytes early',
    );
  }
  if (total > declaredTotal) {
    return HistoryTruncated(
      byteLength: total,
      detail: '${total - declaredTotal} bytes follow the declared payload',
    );
  }
  final expected = 'crc32:${crc32Hex(utf8.encode(payloadText))}';
  if (expected.toLowerCase() != checksum.trim().toLowerCase()) {
    return HistoryChecksumMismatch(expected: expected, found: checksum.trim());
  }

  Object? payload;
  try {
    payload = jsonDecode(payloadText);
  } on FormatException {
    return HistoryTruncated(
      byteLength: total,
      detail: 'the payload is not a complete document',
    );
  }
  if (payload is! Map<String, Object?>) {
    return HistoryTruncated(
      byteLength: total,
      detail: 'the payload is not an object',
    );
  }

  return adoptPayload(
    payload,
    createdAt: when,
    appVersion: appVersion,
    schemaVersion: schemaVersion,
    formatVersion: formatVersion,
  );
}

/// Validates a decoded payload and builds an archive from it.
///
/// A table the payload does not mention counts as empty; the manifest
/// comparison below is what catches a payload that has quietly lost one.
HistoryOutcome adoptPayload(
  Map<String, Object?> payload, {
  required DateTime createdAt,
  required String appVersion,
  required int schemaVersion,
  required int formatVersion,
}) {
  if (formatVersion != kHistoryFormatVersion) {
    return HistoryUnknownVersion.format(formatVersion);
  }
  if (schemaVersion != migrationSchemaVersion) {
    return HistoryUnknownVersion.schema(schemaVersion);
  }
  try {
    return _adoptChecked(
      payload,
      createdAt: createdAt,
      appVersion: appVersion,
      schemaVersion: schemaVersion,
      formatVersion: formatVersion,
    );
  } on HistoryRejected catch (rejection) {
    return HistoryContentRejected(rejection);
  }
}

/// [adoptPayload]'s body, refusing by throwing.
///
/// Separate only so that the refusal paths can throw: a function that both
/// throws and returns a value has to be read twice to see which failures are
/// which, and this one has eight.
HistoryOutcome _adoptChecked(
  Map<String, Object?> payload, {
  required DateTime createdAt,
  required String appVersion,
  required int schemaVersion,
  required int formatVersion,
}) {
  final tables = <HistoryTable, List<HistoryRow>>{};
  final raw = payload['tables'];
  if (raw is! Map<String, Object?>) {
    throw const HistoryRejected(
      HistoryRejectionKind.malformedPayload,
      detail: 'no tables object',
    );
  }
  for (final entry in raw.entries) {
    final table = _tableNamed(entry.key);
    if (table == null) {
      throw HistoryRejected(
        HistoryRejectionKind.unknownTable,
        table: entry.key,
      );
    }
    if (entry.value is! List) {
      throw HistoryRejected(
        HistoryRejectionKind.malformedPayload,
        table: entry.key,
        detail: 'not a list of rows',
      );
    }
    final spec = historySpecOf(table);
    final rows = <HistoryRow>[];
    for (final rawRow in entry.value as List<Object?>) {
      if (rawRow is! Map<String, Object?>) {
        throw HistoryRejected(
          HistoryRejectionKind.malformedPayload,
          table: entry.key,
          detail: 'a row is not an object',
        );
      }
      final row = <String, HistoryValue?>{};
      for (final cell in rawRow.entries) {
        final column = spec.column(cell.key);
        if (column == null) {
          throw HistoryRejected(
            HistoryRejectionKind.unknownColumn,
            table: entry.key,
            column: cell.key,
          );
        }
        row[column.name] = cellFromJson(column, cell.value);
      }
      rows.add(row);
    }
    tables[table] = rows;
  }
  final manifestJson = payload['manifest'];
  if (manifestJson is! Map<String, Object?>) {
    throw const HistoryRejected(
      HistoryRejectionKind.malformedPayload,
      detail: 'no manifest',
    );
  }
  final stored = _manifestFromJson(manifestJson);
  final recomputed = HistoryManifest.of(tables, accountJid: stored.accountJid);
  if (!recomputed.sameAs(stored)) {
    throw const HistoryRejected(
      HistoryRejectionKind.manifestMismatch,
      detail: 'the counts or the date range do not match the rows',
    );
  }
  return _archiveFromTables(
    tables,
    manifest: stored,
    createdAt: createdAt,
    appVersion: appVersion,
    schemaVersion: schemaVersion,
    formatVersion: formatVersion,
  );
}

/// The header's marker plus the quote and brace that must follow it, used to
/// recognise our own file before trying to parse a header that may be half a
/// file.
const String _markerPrefix = '{"magic":"$kHistoryMagic"';

HistoryTable? _tableNamed(String name) {
  for (final table in HistoryTable.values) {
    if (table.tableName == name) return table;
  }
  return null;
}

HistoryManifest _manifestFromJson(Map<String, Object?> json) {
  final raw = json['counts'];
  if (raw is! Map<String, Object?>) {
    throw const HistoryRejected(
      HistoryRejectionKind.malformedPayload,
      detail: 'the manifest has no counts',
    );
  }
  final counts = <HistoryTable, int>{};
  for (final entry in raw.entries) {
    final table = _tableNamed(entry.key);
    if (table == null) {
      throw HistoryRejected(
        HistoryRejectionKind.unknownTable,
        table: entry.key,
      );
    }
    final count = entry.value;
    if (count is! int || count < 0) {
      throw HistoryRejected(
        HistoryRejectionKind.wrongType,
        table: entry.key,
        detail: 'not a row count',
      );
    }
    counts[table] = count;
  }
  final jid = json['accountJid'];
  return HistoryManifest(
    counts: counts,
    oldest: _stampFromJson(json['oldest']),
    newest: _stampFromJson(json['newest']),
    accountJid: jid is String ? jid : '',
  );
}

DateTime? _stampFromJson(Object? json) {
  if (json == null) return null;
  if (json is! String) {
    throw const HistoryRejected(
      HistoryRejectionKind.wrongType,
      detail: 'a manifest timestamp is not text',
    );
  }
  final parsed = DateTime.tryParse(json);
  if (parsed == null) {
    throw const HistoryRejected(
      HistoryRejectionKind.wrongType,
      detail: 'a manifest timestamp is not ISO-8601',
    );
  }
  return parsed.toUtc();
}

Map<String, Object?> _rowJson(HistoryTableSpec spec, HistoryRow row) {
  final out = <String, Object?>{};
  // Spec order, not map order, so the file is byte-identical for identical
  // data no matter how the caller built the row.
  for (final column in spec.columns) {
    out[column.name] = _cellJson(row[column.name]);
  }
  return out;
}

Object? _cellJson(HistoryValue? cell) => switch (cell) {
  null => null,
  HistoryText(:final value) => value,
  HistoryNumber(:final value) => value,
  HistoryFlag(:final value) => value,
  HistoryStamp(:final value) => value.toUtc().toIso8601String(),
};

HistoryOutcome _archiveFromTables(
  Map<HistoryTable, List<HistoryRow>> tables, {
  required HistoryManifest manifest,
  required DateTime createdAt,
  required String appVersion,
  required int schemaVersion,
  required int formatVersion,
}) {
  try {
    for (final spec in kHistoryTables.values) {
      for (final row in tables[spec.table] ?? const <HistoryRow>[]) {
        final rejection = rowRejection(spec.table, row);
        if (rejection != null) throw rejection;
      }
    }
    return HistoryOk(
      HistoryArchive._(
        tables: Map<HistoryTable, List<HistoryRow>>.unmodifiable({
          for (final table in HistoryTable.values)
            table: List<HistoryRow>.unmodifiable(
              tables[table] ?? const <HistoryRow>[],
            ),
        }),
        manifest: manifest,
        createdAt: createdAt,
        appVersion: appVersion,
        schemaVersion: schemaVersion,
        formatVersion: formatVersion,
      ),
    );
  } on HistoryRejected catch (rejection) {
    return HistoryContentRejected(rejection);
  }
}

/// A short printable description of what an unreadable file starts with.
///
/// Bounded and stripped of anything unprintable because it goes into a log: the
/// bytes of a file the user picked are not ours to reproduce anywhere.
String _head(String text, [int limit = 32]) {
  final taken = text.length > limit ? text.substring(0, limit) : text;
  final buffer = StringBuffer();
  for (final unit in taken.codeUnits) {
    buffer.write(unit >= 0x20 && unit < 0x7f ? String.fromCharCode(unit) : '.');
  }
  return buffer.toString();
}

/// What reading an archive produced.
///
/// Sealed, and exhaustive in [problem], because "each failure needs its own
/// actionable outcome" stops being true the moment somebody adds a case and
/// does not give it a sentence: the user is then told "corrupt", which is the
/// one answer that is wrong for most of what can go wrong.
sealed class HistoryOutcome {
  const HistoryOutcome();

  /// True when there is an archive to restore.
  bool get ok => this is HistoryOk;

  /// The archive, or null when there is nothing to restore.
  HistoryArchive? get archive => switch (this) {
    HistoryOk(:final archive) => archive,
    _ => null,
  };

  String get problem;
}

final class HistoryOk extends HistoryOutcome {
  const HistoryOk(this.archive);

  @override
  final HistoryArchive archive;

  @override
  String get problem => 'read ${archive.manifest.messageCount} messages';
}

/// The file is not one of ours.
final class HistoryInvalidMarker extends HistoryOutcome {
  const HistoryInvalidMarker({required this.found});

  /// The first bytes of the file, printable and bounded. Diagnostics only.
  final String found;

  @override
  String get problem =>
      'not a history payload: the file does not begin with the history payload marker '
      '(found "$found")';
}

/// The file is incomplete, or the header does not hold together.
///
/// One outcome for every way the bytes can stop making sense before the
/// checksum is reached, because from the user's side they are the same event —
/// the file they picked did not survive the trip — and the advice is the same.
/// Kept apart from [HistoryChecksumMismatch], which means the file is complete
/// and says something different.
final class HistoryTruncated extends HistoryOutcome {
  const HistoryTruncated({required this.byteLength, required this.detail});

  final int byteLength;
  final String detail;

  @override
  String get problem => 'incomplete ($byteLength bytes): $detail';
}

/// The file is intact and is not in a version this build reads.
///
/// Distinct from every kind of damage, because the file is fine and the fix is
/// on this side of it.
final class HistoryUnknownVersion extends HistoryOutcome {
  const HistoryUnknownVersion.format(this.found)
    : supported = kHistoryFormatVersion,
      _kind = 'format';
  const HistoryUnknownVersion.schema(this.found)
    : supported = migrationSchemaVersion,
      _kind = 'schema';

  final int found;
  final int supported;
  final String _kind;

  @override
  String get problem =>
      'written in history payload $_kind $found; this build reads $_kind $supported';
}

/// The payload is not the bytes the header described.
final class HistoryChecksumMismatch extends HistoryOutcome {
  const HistoryChecksumMismatch({required this.expected, required this.found});

  final String expected;
  final String found;

  @override
  String get problem =>
      'the payload does not match the header ($found, expected $expected)';
}

/// The file is intact but something in it may not be restored.
final class HistoryContentRejected extends HistoryOutcome {
  const HistoryContentRejected(this.reason);

  final HistoryRejected reason;

  @override
  String get problem => reason.problem;
}
