// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class _Service extends Fake implements XmppService {
  @override
  Set<String> blockedJids = {};
  Completer<void>? pending;
  final corrections = <(String, String, Track, String?)>[];
  @override
  Future<SendOutcome> sendOnTrack(
    JID to,
    String body, {
    required Track track,
    bool requestReceipt = true,
    String? replyTo,
    String? quoteBody,
    String? quoteAuthor,
    String? oobUrl,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    String messageType = 'chat',
    StickerSendShape? sticker,
  }) async {
    corrections.add((to.toString(), messageType, track, correctionId));
    await pending?.future;
    return SendOutcome(stanzaId: 'new', track: track);
  }
}

class _Session extends Fake implements XmppSession {
  @override
  final _Service xmpp = _Service();
  @override
  late AppDatabase db;
  @override
  late final messages = XmppMessageStore(db);
}

void main() {
  const id = 'alice@example.org';
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.upsertChat(id);
  });
  tearDown(() => db.close());

  test(
    'reopening a chat during handoff shows only the pending bubble',
    () async {
      final session = _Session()..db = db;
      final pending = session.xmpp.pending = Completer<void>();
      await db.acknowledgePlaintext(id);
      const draft = '  original draft  ';
      await db.setDraft(id, draft);
      var disposed = false;
      final finish = db.beginDraftHandoff(id);
      final reopened = db.draft(id);
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'pending',
          isDisposed: () => disposed,
          pinnedTrack: Track.none,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({
              required contact,
              required alternative,
            }) async => false,
            askTrackSubstitute: ({
              required blocked,
              required alternative,
            }) async => null,
          ),
        ),
      );
      final sending = service.sendText(
        'cleaned',
        l10n: lookupAppLocalizations(const Locale('en')),
        onQueued: () {
          disposed = true;
          finish();
        },
        submittedDraft: draft,
      );
      expect(await reopened, isNull);
      final row = await db.messageWithStanzaId(id, 'pending');
      expect(row?.body, 'cleaned');
      expect(row?.sendStatus, MessageSendStatus.waiting);
      await db.setDraft(id, draft);
      pending.complete();
      expect((await sending).sent, isTrue);
      expect(
        (await db.messageWithStanzaId(id, 'pending'))?.sendStatus,
        MessageSendStatus.send,
      );
      expect(await db.draft(id), draft);
    },
  );

  test(
    'cancelling a prompt removes the placeholder and restores the raw draft',
    () async {
      final session = _Session()..db = db;
      const draft = '  original  ';
      await db.setDraft(id, draft);
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'cancelled',
          pinnedTrack: Track.none,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({required contact, required alternative}) async {
              expect(await db.draft(id), isNull);
              expect(await db.messageWithStanzaId(id, 'cancelled'), isNotNull);
              return false;
            },
            askTrackSubstitute: ({
              required blocked,
              required alternative,
            }) async => null,
          ),
        ),
      );
      final result = await service.sendText(
        'cleaned',
        l10n: lookupAppLocalizations(const Locale('en')),
        submittedDraft: draft,
        onQueued: () {},
      );
      expect(result.queued, isFalse);
      expect(await db.draft(id), draft);
      expect(await db.messageWithStanzaId(id, 'cancelled'), isNull);
    },
  );

  test('edits retain the room, private recipient and original track', () async {
    final session = _Session()..db = db;
    await db.upsertChat(id, isGroup: true, mucNick: 'me');
    await db.acknowledgePlaintext(id);
    final service = XmppMessaging(
      session,
      id,
      XmppSendOptions(
        isGroup: true,
        mucEncryptable: true,
        mucPmNick: 'different',
        confirm: ChatTrackConfirm(
          confirmPlaintext: ({required contact, required alternative}) async =>
              false,
          askTrackSubstitute: ({
            required blocked,
            required alternative,
          }) async => null,
        ),
      ),
    );
    for (final track in Track.values) {
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'old',
          incoming: false,
          sendStatus: const Value(MessageSendStatus.send),
          stanzaId: Value(track.name),
          encMode: Value(track.stored),
        ),
        privateRecipient: track == Track.none ? 'original' : null,
      );
      expect(
        await service.submitCorrection(
          track.name,
          'new',
          l10n: lookupAppLocalizations(const Locale('en')),
        ),
        isNull,
      );
      expect(session.xmpp.corrections.last, (
        track == Track.none ? '$id/original' : id,
        track == Track.none ? 'chat' : 'groupchat',
        track,
        track.name,
      ));
      expect((await db.messageWithStanzaId(id, track.name))!.body, 'new');
    }
  });

  test(
    'private recipient survives a failed send until the row is discarded',
    () async {
      await XmppMessageStore(db).insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'private',
          incoming: false,
          stanzaId: const Value('private'),
          sendStatus: const Value(MessageSendStatus.sendFailed),
        ),
        privateRecipient: 'alice',
      );
      final row = (await db.messageWithStanzaId(id, 'private'))!;
      expect(await db.metaValue('pm:private'), 'alice');
      expect((await db.discardFailed(row.id, 'elsewhere')).count, 0);
      expect((await db.discardFailed(row.id, id)).count, 1);
      expect(await db.metaValue('pm:private'), isNull);
    },
  );
}
