// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

Widget _app(Widget home, {bool accessible = false}) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: accessible ? ThemeData.dark() : ThemeData.light(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      accessibleNavigation: accessible,
      disableAnimations: accessible,
      textScaler: TextScaler.linear(accessible ? 1.8 : 1),
      viewInsets: EdgeInsets.only(bottom: accessible ? 240 : 0),
    ),
    child: Padding(
      padding: const EdgeInsets.only(top: 38),
      child: ShellOverlay(child: child!),
    ),
  ),
  home: home,
);

void main() {
  testWidgets('a stale reminder cannot dismiss an actionable result', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const Scaffold(body: Text('page'))));
    final notices = AppNotice.of(tester.element(find.text('page')));
    final reminder = Object();
    notices.info('pending', key: reminder);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
    var restored = 0;
    notices.success(
      'archived',
      action: (label: 'Undo', onPressed: () => restored++),
    );
    notices.dismiss(reminder);
    await tester.pumpAndSettle();
    expect(find.text('pending'), findsNothing);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(restored, 1);
    expect(find.text('archived'), findsNothing);
    notices.warning('partial');
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('partial'), findsNothing);
  });

  testWidgets('a scoped reminder dismisses only its own notice', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const Scaffold(body: Text('page'))));
    final notices = AppNotice.of(tester.element(find.text('page')));
    final reminder = Object();
    notices.info('pending', key: reminder);
    await tester.pumpAndSettle();
    notices.dismiss(reminder);
    await tester.pumpAndSettle();
    expect(find.text('pending'), findsNothing);
  });

  testWidgets('two panes share one error and refresh its timeout', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Row(
          children: [
            Expanded(child: Scaffold(body: Text('left'))),
            Expanded(child: Scaffold(body: Text('right'))),
          ],
        ),
      ),
    );
    final left = AppNotice.of(tester.element(find.text('left')));
    final right = AppNotice.of(tester.element(find.text('right')));
    expect(left, same(right));
    left.error('failed');
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    final card = find
        .ancestor(of: find.text('failed'), matching: find.byType(Material))
        .first;
    expect(tester.getCenter(card).dx, closeTo(400, 1));
    expect(tester.getSize(card).width, 800);
    expect(
      tester.getTopLeft(card).dy,
      38 + AppDimens.chatToolbarHeight(tester.element(card)),
    );
    final background = tester.widget<Material>(card).color!;
    final foreground = tester.widget<Text>(find.text('failed')).style!.color!;
    expect(background.computeLuminance(), lessThan(.08));
    expect(
      (foreground.computeLuminance() + .05) /
          (background.computeLuminance() + .05),
      greaterThan(7),
    );
    await tester.pump(const Duration(seconds: 4));
    right.error('failed');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('failed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('failed'), findsNothing);
  });

  for (final dark in [false, true]) {
    testWidgets('desktop global notice clears only the caption, dark=$dark', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          TwoColumnLayout(
            list: Scaffold(appBar: AppBar(title: const Text('Search'))),
            detail: const Scaffold(body: Text('Details')),
          ),
          accessible: dark,
        ),
      );
      final notices = AppNotice.of(
        tester.element(find.byType(TwoColumnLayout)),
      );
      final colors = <Color>{};
      for (final icon in [
        Icons.info_outline,
        Icons.check_circle_outline,
        Icons.warning_amber_rounded,
        Icons.error_outline,
      ]) {
        if (icon == Icons.info_outline) notices.info('status');
        if (icon == Icons.check_circle_outline) notices.success('status');
        if (icon == Icons.warning_amber_rounded) notices.warning('status');
        if (icon == Icons.error_outline) notices.error('status');
        await tester.pumpAndSettle();
        final card = find
            .ancestor(of: find.text('status'), matching: find.byType(Material))
            .first;
        expect(tester.getRect(card).top, 38 + AppDimens.bannerTopGap);
        expect(tester.getRect(card).center.dx, 400);
        final color = tester.widget<Icon>(find.byIcon(icon)).color!;
        colors.add(color);
        final bg =
            tester.widget<Material>(card).color!.computeLuminance() + .05;
        final fg = color.computeLuminance() + .05;
        expect(bg > fg ? bg / fg : fg / bg, greaterThanOrEqualTo(3));
      }
      expect(colors, hasLength(4));
      AppNotice.of(tester.element(find.text('Details'))).success('local');
      await tester.pumpAndSettle();
      final local = find
          .ancestor(of: find.text('local'), matching: find.byType(Material))
          .first;
      expect(tester.getRect(local).top, 38 + AppDimens.bannerTopGap);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }

  testWidgets(
    'desktop notice stays below the title and follows its resizable pane',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1120, 850);
      addTearDown(tester.view.reset);
      var opened = false;
      await tester.pumpWidget(
        _app(
          Padding(
            padding: AppDimens.workspaceInsets,
            child: TwoColumnLayout(
              resizable: true,
              list: Scaffold(appBar: AppBar(title: const Text('Chats'))),
              detail: Builder(
                builder: (context) => Scaffold(
                  appBar: AppBar(
                    toolbarHeight: AppDimens.chatToolbarHeight(context),
                    title: TextButton(
                      onPressed: () => opened = true,
                      child: const Text('Group title'),
                    ),
                  ),
                  body: const Text('messages'),
                  bottomNavigationBar: const SizedBox(
                    height: 56,
                    child: Text('composer'),
                  ),
                ),
              ),
            ),
          ),
          accessible: true,
        ),
      );
      final title = find.text('Group title');
      final header = find.ancestor(of: title, matching: find.byType(AppBar));
      final initial = tester.getRect(header);
      final composer = tester.getRect(find.text('composer'));
      AppNotice.of(tester.element(title)).info('copied');
      await tester.pumpAndSettle();
      final banner = find
          .ancestor(of: find.text('copied'), matching: find.byType(Material))
          .first;
      final bounds = tester.getRect(banner);
      expect(bounds.width, 600);
      expect(bounds.center.dx, closeTo(initial.center.dx, .01));
      expect(bounds.top, initial.bottom + 6);
      final material = tester.widget<Material>(banner);
      expect(
        material.borderRadius,
        BorderRadius.circular(AppDimens.menuRadius),
      );
      expect(material.elevation, greaterThan(0));
      expect(bounds.bottom, lessThan(composer.top));
      expect(tester.getRect(header), initial);
      expect(tester.getRect(find.text('composer')), composer);
      final background = tester.widget<Material>(banner).color!;
      final foreground = tester.widget<Text>(find.text('copied')).style!.color!;
      final lighter =
          background.computeLuminance() > foreground.computeLuminance()
          ? background.computeLuminance()
          : foreground.computeLuminance();
      final darker =
          background.computeLuminance() > foreground.computeLuminance()
          ? foreground.computeLuminance()
          : background.computeLuminance();
      expect((lighter + .05) / (darker + .05), greaterThan(7));
      await tester.tap(title);
      expect(opened, isTrue);
      await tester.drag(
        find.byKey(const ValueKey('workspace-divider')),
        const Offset(180, 0),
      );
      await tester.pumpAndSettle();
      final resized = tester.getRect(header);
      expect(tester.getRect(banner).left, closeTo(resized.left + 16, .01));
      expect(tester.getRect(banner).right, closeTo(resized.right - 16, .01));
      final chats = find.text('Chats');
      AppNotice.of(tester.element(chats)).success('archived');
      await tester.pumpAndSettle();
      expect(find.text('copied'), findsNothing);
      final archive = find
          .ancestor(of: find.text('archived'), matching: find.byType(Material))
          .first;
      expect(tester.getRect(archive).right, lessThan(resized.left));
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('archived'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('task errors replace in place and close independently', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Row(
          children: [
            Expanded(child: Scaffold(body: Text('main'))),
            Expanded(
              child: ShellOverlay(child: Scaffold(body: Text('task'))),
            ),
          ],
        ),
      ),
    );
    final main = AppNotice.of(tester.element(find.text('main')));
    final task = AppNotice.of(tester.element(find.text('task')));
    final dismissOld = main.error('old');
    await tester.pumpAndSettle();
    main.error('current');
    dismissOld();
    task.error('local');
    await tester.pumpAndSettle();
    expect(find.text('old'), findsNothing);
    expect(find.text('local'), findsOneWidget);
    expect(find.text('current'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();
    expect(find.text('current'), findsNothing);
    expect(find.text('local'), findsOneWidget);
    final taskBanner = find
        .ancestor(of: find.text('local'), matching: find.byType(Material))
        .first;
    expect(tester.getRect(taskBanner).left, 400);
    expect(tester.getRect(taskBanner).width, 400);
    await tester.pumpWidget(const SizedBox());
    task.error('late');
    await tester.pumpAndSettle();
    expect(find.text('late'), findsNothing);
  });

  testWidgets(
    'narrow accessible layout keeps actions reachable above keyboard',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(const Scaffold(body: Text('page')), accessible: true),
      );
      final context = tester.element(find.text('page'));
      final l = context.l10n;
      var count = 0;
      AppNotice.of(context)
          .error('failed', details: 'long details ' * 20, retry: () => count++);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 20));
      expect(find.text(l.details), findsOneWidget);
      await tester.ensureVisible(find.text(l.details));
      await tester.tap(find.text(l.details));
      await tester.pumpAndSettle();
      expect(find.textContaining('long details'), findsOneWidget);
      await tester.ensureVisible(find.text(l.retry));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text(l.retry)).dy, lessThan(400));
      await tester.tap(find.text(l.retry));
      await tester.pumpAndSettle();
      expect(count, 1);
      expect(find.text('failed'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
