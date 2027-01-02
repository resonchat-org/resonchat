// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/chat_background.dart';
import 'package:resonchat/security/vault.dart';

void main() {
  test(
    'browser wallpaper slots are independent and require the vault',
    () async {
      const first = '/wallpaper/0', second = '/wallpaper/1';
      final bytes = img.encodePng(img.Image(width: 64, height: 32));
      final photo = await WallpaperImage.read(Stream.value(bytes));
      await writeChatBackground(first, photo);
      addTearDown(() => deleteChatBackground(first));
      await writeChatBackground(second, photo);
      addTearDown(() => deleteChatBackground(second));
      expect(await readChatBackground(first), bytes);
      await deleteChatBackground(first);
      expect(await readChatBackground(first), isNull);
      final vault = Vault.instance;
      await vault.change(next: '1234');
      try {
        await vault.lock();
        expect(await readChatBackground(second), isNull);
        await expectLater(writeChatBackground(first, photo), throwsStateError);
      } finally {
        await vault.unlock('1234');
        await vault.change(current: '1234');
      }
      expect(await readChatBackground(second), bytes);
    },
  );
}
