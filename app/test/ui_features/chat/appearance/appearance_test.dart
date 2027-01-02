// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';
import 'package:test/test.dart';

import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';

void main() {
  test(
    'a global preference preserves the original slot and normalized edits',
    () {
      const original = ChatAppearance(
        wallpaper: Wallpaper.custom,
        imageSlot: 1,
        crop: Rect.fromLTRB(.1, .2, .7, .9),
        transform: PhotoTransform(turns: 3, mirrored: true, angle: -12.5),
        blur: 7.5,
        filter: WallpaperFilter.cool,
        strength: .25,
      );
      final raw = original.toPreference();
      expect(raw, isNot(contains('bubble')));
      final decoded = ChatAppearance.fromPreference(raw);
      expect(decoded.toPreference(), raw);
      expect(decoded.imageKey, '/wallpaper/1');
      expect(decoded.replacementSlot, 0);
    },
  );

  test('global settings clamp finite ranges and ignore invalid names and slots', () {
    for (final extra in [
      '"angle":1e999',
      '"turns":4',
      '"mirrored":1',
      '"angle":-46',
    ]) {
      final photo = ChatAppearance.fromPreference(
        '{"pattern":"custom","image":1,$extra}',
      );
      expect(photo.transform.isIdentity, isTrue);
      expect(photo.wallpaper, Wallpaper.custom);
    }
    final high = ChatAppearance.fromPreference(
      '{"pattern":"custom","image":2,"filter":"other","blur":80,"strength":2}',
    );
    expect(high.wallpaper, Wallpaper.none);
    expect(high.imageKey, isNull);
    expect(high.filter, WallpaperFilter.none);
    expect(high.blur, ChatAppearance.maxBlur);
    expect(high.strength, 1);
    final low = ChatAppearance.fromPreference(
      '{"pattern":"unknown","filter":"theme","blur":-1,"strength":-1}',
    );
    expect(low.wallpaper, Wallpaper.none);
    expect(low.filter, WallpaperFilter.theme);
    expect(low.blur, 0);
    expect(low.strength, 0);
    for (final raw in ['bad', '[]', 'null', '{"blur":1e999,"strength":"1"}']) {
      expect(
        ChatAppearance.fromPreference(raw).toPreference(),
        const ChatAppearance().toPreference(),
      );
    }
  });

  test(
    'retired global patterns become plain without dropping the saved photo',
    () {
      for (final name in ['dots', 'diagonal', 'rings', 'stripes', 'gradient']) {
        final old = ChatAppearance.fromPreference(
          '{"pattern":"$name","image":1,"crop":[0,0,0.5,1]}',
        );
        expect(old.wallpaper, Wallpaper.none);
        expect(old.imageKey, '/wallpaper/1');
        expect(old.crop, const Rect.fromLTRB(0, 0, .5, 1));
      }
    },
  );

  test('a malformed crop never discards an otherwise valid selection', () {
    for (final crop in [
      'null',
      '[0,0,1]',
      '[0,0,0,1]',
      '[0,1,1,0]',
      '[-1,0,1,1]',
      '[0,0,1,2]',
      '[0,"x",1,1]',
      '[0,0,1e-300,1]',
    ]) {
      final result = ChatAppearance.fromPreference(
        '{"pattern":"custom","image":0,"crop":$crop}',
      );
      expect(result.crop, ChatAppearance.fullImage, reason: crop);
      expect(result.wallpaper, Wallpaper.custom);
      expect(result.imageKey, '/wallpaper/0');
    }
  });

  test('only legacy photos survive, regardless of the bubble style', () {
    for (final tail in ['0', '1', '2', 'x', '0???']) {
      final photo = ChatAppearance.decode('6$tail');
      expect(photo.wallpaper, Wallpaper.custom);
      expect(photo.imageKey, isNull);
      for (final index in ['0', '1', '2', '3', '4', '5']) {
        expect(ChatAppearance.decode('$index$tail').wallpaper, Wallpaper.none);
      }
    }
    for (final raw in [null, '', '6', '99', 'zz']) {
      expect(ChatAppearance.decode(raw).wallpaper, Wallpaper.none);
    }
  });
}
