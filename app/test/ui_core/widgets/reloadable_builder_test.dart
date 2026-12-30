// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_core/widgets/reloadable_builder.dart';

void main() {
  testWidgets('only a new revision loads again and stale results stay hidden', (
    tester,
  ) async {
    final requests = <Completer<String>>[];
    Future<void> show(int revision) => tester.pumpWidget(
      ReloadableBuilder<String>(
        revision: revision,
        load: () {
          final request = Completer<String>();
          requests.add(request);
          return request.future;
        },
        builder: (_, snapshot) =>
            Text(snapshot.data ?? 'loading', textDirection: TextDirection.ltr),
      ),
    );
    await show(0);
    await show(0);
    expect(requests, hasLength(1));
    await show(1);
    expect(requests, hasLength(2));
    requests.last.complete('current');
    await tester.pumpAndSettle();
    requests.first.complete('stale');
    await tester.pumpAndSettle();
    expect(find.text('current'), findsOneWidget);
  });

  testWidgets('a synchronous loader exception is delivered to the builder', (
    tester,
  ) async {
    final error = StateError('closed');
    Object? received;
    await tester.pumpWidget(
      ReloadableBuilder<String>(
        load: () => throw error,
        builder: (_, snapshot) {
          received = snapshot.error;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(received, same(error));
  });
}
