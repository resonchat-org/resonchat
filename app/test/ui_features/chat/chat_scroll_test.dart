// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_features/chat/chat_scroll.dart';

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
    bool loading = false,
    GlobalKey? target,
  }) => Directionality(
    textDirection: TextDirection.ltr,
    child: NotificationListener<ScrollNotification>(
      onNotification: scroll.handleNotification,
      child: ListView.builder(
        controller: scroll,
        reverse: true,
        physics: const ClampingScrollPhysics(),
        itemCount: count + (loading ? 1 : 0),
        itemBuilder: (_, i) => SizedBox(
          key: i == 30 && target != null
              ? target
              : ValueKey(i == count ? 'spinner' : 'message-$i'),
          height: i == count ? 48 : (i.isEven ? 40 : 80),
        ),
      ),
    ),
  );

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
    scrollToRow(
      controller: scroll,
      key: target,
      locate: () => (index: count - 31, count: count),
      animate: false,
    );
    count = 90;
    await tester.pumpWidget(transcript(count: count, target: target));
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(ListView));
    final row = tester.getRect(find.byKey(target));
    expect(row.top, greaterThanOrEqualTo(viewport.top));
    expect(row.bottom, lessThanOrEqualTo(viewport.bottom));
    expect(loads, 0);
  });

  testWidgets('queued placement cannot follow a detached list', (tester) async {
    await tester.pumpWidget(transcript());
    var calls = 0;
    scrollToRow(
      controller: scroll,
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
    scrollToRow(
      controller: scroll,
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
      scrollToRow(
        controller: scroll,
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
    scrollToRow(
      controller: scroll,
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
    scrollToLatest(controller: scroll, animate: false);
    scroll.position.pointerScroll(220);
    await tester.pump();
    expect(scroll.offset, 220);
    scrollToLatest(controller: scroll, animate: false);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
  });

  testWidgets('a wheel interrupts an animated follow even after it settles', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.jumpTo(360);
    var completed = false;
    scrollToLatest(controller: scroll, onDone: () => completed = true);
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
    scrollToRow(
      controller: scroll,
      key: GlobalKey(),
      locate: () => (index: 0, count: 40),
      animate: false,
    );
    await tester.pump();
    scrollToLatest(controller: scroll, animate: false);
    await tester.pumpWidget(transcript(count: 80));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(loads, 0);
  });

  testWidgets('dragging at the clamped oldest edge still requests history', (
    tester,
  ) async {
    await tester.pumpWidget(transcript());
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(loads, 0);
    await tester.drag(find.byType(ListView), const Offset(0, 120));
    expect(loads, greaterThan(0));
  });
}
