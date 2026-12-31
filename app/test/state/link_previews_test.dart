// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/link_preview.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/media/web_preview.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/net/socks5_config.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/chat_preferences.dart';
import 'package:resonchat/state/link_previews.dart';
import 'package:resonchat/state/providers.dart';

class _Session extends Fake implements AccountSession, Timeline {
  PreviewAccess access = PreviewAccess.automatic;
  @override
  Timeline timeline(String id) => this;
  @override
  Future<PreviewAccess> previewAccess(
    ChatMessage message, {
    PreviewResource resource = PreviewResource.attachment,
  }) async {
    expect(resource, PreviewResource.link);
    return access;
  }
}

class _Fetcher extends WebPreviewFetcher {
  int hits = 0;
  @override
  Future<LinkPreview> fetch(PreviewAllowed approved) async {
    hits++;
    return mergePreview(
      detectedUrl: approved.url,
      announced: OutOfBandData.tryParse(url: approved.url, title: 'Hello'),
    )!;
  }
}

void main() {
  test(
    'only manual requests may load a restricted URL, even when cached',
    () async {
      final session = _Session();
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final fetcher = _Fetcher();
      final cache = WebPreviewCache(fetcher);
      addTearDown(cache.close);
      final container = ProviderContainer(
        overrides: [
          globalDatabaseProvider.overrideWithValue(db),
          accountSessionProvider('a').overrideWithValue(session),
          webPreviewCacheProvider('a').overrideWithValue(cache),
        ],
      );
      addTearDown(container.dispose);
      final toggle = container.read(automaticLinkPreviewsProvider.notifier);
      await toggle.setEnabled(true);
      const url = 'https://example.org/story';
      Future<LinkResult?> load({bool manual = false}) async {
        final provider = linkPreviewProvider((
          chat: const ChatRef(accountId: 'a', conversationId: 'room'),
          message: ChatMessage(
            id: 'm',
            conversationId: 'room',
            sender: 'sender',
            body: url,
            timestamp: DateTime.utc(2026),
            security: const MessageSecurity.plaintext(),
            incoming: true,
            sendStatus: 0,
          ),
          url: url,
          manual: manual,
        ));
        final sub = container.listen(provider, (_, _) {});
        try {
          return await container.read(provider.future);
        } finally {
          sub.close();
        }
      }

      expect((await load())?.card?.displayTitle, 'Hello');
      expect((await load())?.card?.displayTitle, 'Hello');
      expect(fetcher.hits, 1);
      session.access = PreviewAccess.manual;
      expect((await load())?.manual, isTrue);
      session.access = PreviewAccess.automatic;
      final pending = load();
      await toggle.setEnabled(false);
      expect((await pending)?.manual, isTrue);
      expect((await load())?.manual, isTrue);
      expect((await load(manual: true))?.card?.displayTitle, 'Hello');
      final previous = appNetwork.config;
      addTearDown(() => appNetwork.config = previous);
      appNetwork.config = const Socks5ProxyConfig(enabled: true);
      await container.pump();
      expect((await load())?.manual, isTrue);
      expect((await load(manual: true))?.card?.displayTitle, 'Hello');
      await toggle.setEnabled(true);
      expect((await load())?.card?.displayTitle, 'Hello');
      appNetwork.config = previous;
      await container.pump();
      expect((await load())?.card?.displayTitle, 'Hello');
      session.access = PreviewAccess.denied;
      expect(await load(manual: true), isNull);
      expect(fetcher.hits, 1);
    },
  );
}
