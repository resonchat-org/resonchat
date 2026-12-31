// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_features/chat/timeline/chat_scroll.dart';

void main() {
  late TranscriptScrollController scroll;
  late int loads;
  late int gestures;
  setUp(() {
    loads = gestures = 0;
    scroll = TranscriptScrollController(
      onManualScroll: () => gestures++,
      onOlder: () => loads++,
    );
    addTearDown(scroll.dispose);
  });

  Widget transcript({
    int count = 40,
    int newest = 0,
    double extraHeight = 0,
    bool loading = false,
    EdgeInsets? padding,
    GlobalKey? target,
  }) => Directionality(
    textDirection: TextDirection.ltr,
    child: TranscriptList(
      controller: scroll,
      padding: padding,
      physics: const ClampingScrollPhysics(),
      itemCount: count - newest + (loading ? 1 : 0),
      findChildIndexCallback: (key) {
        if (key is! ValueKey<String> || key.value == 'spinner') return null;
        return int.parse(key.value.substring('message-'.length)) - newest;
      },
      itemBuilder: (_, index) {
        final i = index + newest;
        return SizedBox(
          key: i == 30 && target != null
              ? target
              : ValueKey(i == count ? 'spinner' : 'message-$i'),
          height: i == count
              ? 48
              : (i.isEven ? 40 : 80) + (i == 0 ? extraHeight : 0),
        );
      },
    ),
  );

  for (final width in [360.0, 1024.0]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'real visibility, overlays and tall rows ($width, $brightness)',
        (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          const padding = EdgeInsets.only(top: 64, bottom: 120);
          Widget page(double height) => MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: transcript(padding: padding, extraHeight: height),
            ),
          );
          expect(scroll.readViewport(), isNull);
          await tester.pumpWidget(page(0));
          expect(scroll.readViewport()!.atEnd, isTrue);
          expect(scroll.readViewport()!.indices.first, 0);
          expect(scroll.readViewport(composerHeight: 180), isNull);
          expect(scroll.readViewport(keyboardTop: 440)!.indices.first, 1);
          expect(scroll.readViewport(keyboardTop: 64), isNull);
          scroll.jumpTo(40);
          await tester.pump();
          expect(scroll.nearLatest, isTrue);
          expect(scroll.readViewport()!.atEnd, isFalse);
          expect(scroll.readViewport()!.indices.first, 1);
          expect(find.byKey(const ValueKey('message-0')), findsOneWidget);
          scroll.jumpTo(39);
          await tester.pump();
          expect(scroll.readViewport()!.indices.first, 0);
          scroll.jumpTo(0);
          await tester.pumpWidget(page(900));
          scroll.jumpTo(400);
          await tester.pump();
          expect(scroll.readViewport()!.indices, [0]);
        },
      );
    }
  }

  testWidgets(
    'background, covered route and inactive pane cannot acknowledge',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final key = GlobalKey();
      Widget host(bool enabled) => MaterialApp(
        home: TickerMode(
          enabled: enabled,
          child: KeyedSubtree(key: key, child: transcript()),
        ),
      );
      await tester.pumpWidget(host(true));
      bool visible() => canReadTranscript(key.currentContext!);
      expect(visible(), isTrue);
      final navigator = Navigator.of(key.currentContext!);
      final route = navigator.push(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      expect(visible(), isFalse);
      navigator.pop();
      await tester.pumpAndSettle();
      await route;
      expect(visible(), isTrue);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        expect(visible(), isFalse);
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(host(false));
      expect(visible(), isFalse);
      await tester.pumpWidget(host(true));
      expect(visible(), isTrue);
    },
  );

  testWidgets('resizing a newer row preserves the wheel delta', (tester) async {
    await tester.pumpWidget(transcript());
    scroll.position.pointerScroll(200);
    await tester.pump();
    final row = find.byKey(const ValueKey('message-6'));
    final y = tester.getTopLeft(row).dy;
    scroll.position.pointerScroll(-30);
    await tester.pumpWidget(transcript(extraHeight: 100));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(row).dy, y - 30);
    scroll.position.pointerScroll(-30);
    await tester.pumpWidget(transcript());
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(row).dy, y - 60);
  });

  testWidgets('new rows preserve reading position but follow at zero', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.position.pointerScroll(200);
    await tester.pump();
    final row = find.byKey(const ValueKey('message-6'));
    final y = tester.getTopLeft(row).dy;
    await tester.pumpWidget(transcript(newest: -1));
    expect(tester.getTopLeft(row).dy, y);
    scroll.position.pointerScroll(-1000);
    await tester.pumpWidget(transcript(newest: -2));
    expect(scroll.offset, 0);
  });

  testWidgets('scrolling back through newly inserted rows never reverses', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.position.pointerScroll(960);
    await tester.pump();
    final row = find.byKey(const ValueKey('message-18'));
    final y = tester.getTopLeft(row).dy;
    scroll.position.pointerScroll(-35);
    await tester.pumpWidget(transcript(newest: -2));
    expect(tester.getTopLeft(row).dy, y - 35);
    for (var i = 0; i < 29; i++) {
      final before = scroll.offset;
      scroll.position.pointerScroll(-35);
      await tester.pump();
      expect(scroll.offset, lessThan(before));
    }
    expect(scroll.offset, 30);
  });

  testWidgets('reply jumps cross clusters of tall and short messages', (
    tester,
  ) async {
    final target = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TranscriptList(
          controller: scroll,
          itemCount: 300,
          findChildIndexCallback: (_) => null,
          itemBuilder: (_, index) => SizedBox(
            key: index == 150 ? target : ValueKey(index),
            height: index < 100 ? 220 : 40,
          ),
        ),
      ),
    );
    scroll.scrollToRow(
      key: target,
      locate: () => (index: 149, count: 300),
      animate: false,
    );
    expect(scroll.readViewport(), isNull);
    await tester.pump();
    expect(scroll.readViewport(), isNull);
    await tester.pumpAndSettle();
    expect(scroll.readViewport()!.indices, contains(150));
    final viewport = tester.getRect(find.byType(TranscriptList));
    expect(find.byKey(target), findsOneWidget);
    expect(viewport.contains(tester.getCenter(find.byKey(target))), isTrue);
  });

  testWidgets('a row jump clears both overlays without moving visible rows', (
    tester,
  ) async {
    final target = GlobalKey();
    const padding = EdgeInsets.only(top: 64, bottom: 120);
    await tester.pumpWidget(transcript(target: target, padding: padding));
    final viewport = padding.deflateRect(
      tester.getRect(find.byType(TranscriptList)),
    );
    scroll.jumpTo(1600);
    await tester.pump();
    for (final alignment in [0.0, 1.0, 0.5]) {
      await Scrollable.ensureVisible(
        target.currentContext!,
        alignment: alignment,
      );
      await tester.pump();
      final before = scroll.offset;
      scroll.scrollToRow(
        key: target,
        locate: () => (index: 9, count: 40),
        animate: false,
      );
      await tester.pumpAndSettle();
      final row = tester.getRect(find.byKey(target));
      expect(row.top, greaterThanOrEqualTo(viewport.top));
      expect(row.bottom, lessThanOrEqualTo(viewport.bottom));
      if (alignment == 0.5) expect(scroll.offset, before);
    }
  });

  testWidgets('a scroll cancels completion of an animated row reveal', (
    tester,
  ) async {
    final target = GlobalKey();
    await tester.pumpWidget(transcript(target: target));
    scroll.jumpTo(1100);
    await tester.pump();
    expect(target.currentContext, isNotNull);
    var completed = false;
    scroll.scrollToRow(
      key: target,
      locate: () => (index: 9, count: 40),
      onDone: () => completed = true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    scroll.position.pointerScroll(-80);
    final offset = scroll.offset;
    await tester.pumpAndSettle();
    expect(scroll.offset, offset);
    expect(completed, isFalse);
  });

  testWidgets('late history pages preserve the row reached during loading', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.position.pointerScroll(1800);
    await tester.pump();
    expect(loads, 1);
    await tester.pumpWidget(transcript(loading: true));
    scroll.position.pointerScroll(-360);
    await tester.pump();
    final row = find.byKey(const ValueKey('message-27'));
    final y = tester.getTopLeft(row).dy;
    final offset = scroll.offset;
    for (final size in [48, 65, 93]) {
      await tester.pumpWidget(transcript(count: size, loading: size < 93));
      await tester.pump();
      expect(tester.getTopLeft(row).dy, y);
      expect(scroll.offset, offset);
    }
    expect(loads, 1);
  });

  testWidgets('target stays visible when history arrives during placement', (
    tester,
  ) async {
    final target = GlobalKey();
    var count = 40;
    await tester.pumpWidget(transcript(count: count, target: target));
    expect(target.currentContext, isNull);
    scroll.scrollToRow(
      key: target,
      locate: () => (index: count - 31, count: count),
      animate: false,
    );
    count = 90;
    await tester.pumpWidget(transcript(count: count, target: target));
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(TranscriptList));
    final row = tester.getRect(find.byKey(target));
    expect(row.top, greaterThanOrEqualTo(viewport.top));
    expect(row.bottom, lessThanOrEqualTo(viewport.bottom));
    expect(loads, 0);
  });

  testWidgets('queued placement cannot follow a detached list', (tester) async {
    await tester.pumpWidget(transcript());
    var calls = 0;
    scroll.scrollToRow(
      key: GlobalKey(),
      locate: () {
        calls++;
        return (index: 0, count: 40);
      },
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(transcript());
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(calls, 0);
  });

  testWidgets('a removed target cannot move the list on a later refresh', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    int? index = 0;
    scroll.scrollToRow(
      key: GlobalKey(),
      locate: () => (index: index, count: 40),
      animate: false,
    );
    await tester.pump();
    final offset = scroll.offset;
    index = null;
    await tester.pumpWidget(transcript(count: 80));
    index = 5;
    await tester.pump();
    expect(scroll.offset, offset);
    expect(loads, 0);
  });

  testWidgets('initial placement runs without a further timeline update', (
    tester,
  ) async {
    expect(scroll.nearLatest, isFalse);
    await tester.pumpWidget(transcript());
    expect(scroll.nearLatest, isTrue);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scroll.scrollToRow(
        key: GlobalKey(),
        locate: () => (index: 0, count: 40),
        animate: false,
      );
    });
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpAndSettle();
    expect(scroll.nearLatest, isFalse);
    expect(loads, 0);
  });

  testWidgets('a drag interrupts pending unread row estimates', (tester) async {
    await tester.pumpWidget(transcript());
    var completed = false;
    scroll.scrollToRow(
      key: GlobalKey(),
      locate: () => (index: 0, count: 40),
      animate: false,
      onDone: () => completed = true,
    );
    await tester.pump();
    expect(scroll.offset, greaterThan(1000));
    expect(loads, 0);
    final finger = await tester.startGesture(const Offset(400, 400));
    await finger.moveBy(const Offset(0, -60));
    await finger.moveBy(const Offset(0, -140));
    final offset = scroll.offset;
    expect(gestures, greaterThan(0));
    expect(offset, lessThan(1750));
    await tester.pumpWidget(transcript(count: 65));
    await tester.pump();
    expect(scroll.offset, offset);
    expect(completed, isFalse);
    expect(loads, 0);
    await finger.up();
  });

  testWidgets('wheel cancels a queued jump and a later explicit jump works', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.scrollToPosition(animate: false);
    scroll.position.pointerScroll(220);
    await tester.pump();
    expect(scroll.offset, 220);
    scroll.scrollToPosition(animate: false);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
  });

  testWidgets('a wheel interrupts an animated follow even after it settles', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.jumpTo(360);
    var completed = false;
    scroll.scrollToPosition(onDone: () => completed = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    scroll.position.pointerScroll(150);
    final offset = scroll.offset;
    await tester.pumpAndSettle();
    expect(scroll.offset, offset);
    expect(completed, isFalse);
  });

  testWidgets('explicit target supersedes a previous unread jump', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.scrollToRow(
      key: GlobalKey(),
      locate: () => (index: 0, count: 40),
      animate: false,
    );
    await tester.pump();
    scroll.scrollToPosition(animate: false);
    await tester.pumpWidget(transcript(count: 80));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(loads, 0);
  });

  testWidgets('a short transcript accepts a pull for older messages', (
    tester,
  ) async {
    await tester.pumpWidget(transcript(count: 3));
    expect(scroll.position.maxScrollExtent, 0);
    await tester.drag(find.byType(TranscriptList), const Offset(0, 100));
    expect(loads, greaterThan(0));
  });

  testWidgets(
    'wheel at the oldest edge can retry after an empty history page',
    (tester) async {
      await tester.pumpWidget(transcript());
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final position = tester.getCenter(find.byType(TranscriptList));
      Future<void> wheel(double delta) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(position: position, scrollDelta: Offset(0, delta)),
        );
        await tester.pump();
      }

      await wheel(-80);
      expect(loads, 1);
      await wheel(-80);
      expect(loads, 2);
      await wheel(80);
      expect(loads, 2);
    },
  );

  testWidgets('dragging at the clamped oldest edge still requests history', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(loads, 0);
    await tester.drag(find.byType(TranscriptList), const Offset(0, 120));
    expect(loads, greaterThan(0));
  });
}
