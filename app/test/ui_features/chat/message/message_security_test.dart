// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/ui_features/chat/message/message_security.dart';

void main() {
  test('both OMEMO variants mark untrusted devices with a cross', () {
    final icons = <(IconData, TrustMark?)>{};
    for (final scheme in [EncryptionScheme.omemo, EncryptionScheme.pqOmemo]) {
      for (final trust in FingerprintTrust.values) {
        final security = MessageSecurity.encrypted(scheme, trust: trust);
        expect(
          security.trustMark == TrustMark.cross,
          trust == FingerprintTrust.untrusted,
        );
        icons.add((security.icon, security.trustMark));
      }
    }
    expect(icons, hasLength(6));
  });

  testWidgets('both locks clear only a narrow stroke around each trust mark', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });

    const scale = 4;
    Future<List<int>> render(Widget child) async {
      final boundary = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(key: boundary, child: child),
          ),
        ),
      );
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      return (await tester.runAsync(() async {
        final image = await box.toImage(pixelRatio: scale.toDouble());
        final bytes = (await image.toByteData())!;
        image.dispose();
        return [
          for (var i = 3; i < bytes.lengthInBytes; i += 4) bytes.getUint8(i),
        ];
      }))!;
    }

    for (final size in [12.0, 13.0]) {
      final width = size.toInt() * scale;
      for (final (scheme, lock) in [
        (EncryptionScheme.omemo, Icons.lock_outline),
        (EncryptionScheme.pqOmemo, Icons.lock),
      ]) {
        final base = await render(Icon(lock, size: size, color: Colors.white));
        for (final (trust, mark) in [
          (FingerprintTrust.undecided, TrustMark.question),
          (FingerprintTrust.verified, TrustMark.check),
          (FingerprintTrust.untrusted, TrustMark.cross),
          (FingerprintTrust.blind, TrustMark.question),
        ]) {
          final pixels = await render(
            MessageSecurityIcon(
              MessageSecurity.encrypted(scheme, trust: trust),
              size: size,
              color: Colors.white,
            ),
          );
          final symbol = await render(
            SizedBox.square(
              dimension: size,
              child: Align(
                alignment: Alignment.bottomRight,
                child: CustomPaint(
                  size: Size.square(size * .56),
                  painter: _MarkOnly(mark),
                ),
              ),
            ),
          );
          final ink = [
            for (var i = 0; i < symbol.length; i++)
              if (symbol[i] > 128)
                Offset((i % width).toDouble(), (i ~/ width).toDouble()),
          ];
          expect(ink, isNotEmpty);
          var gap = 0;
          for (var i = 0; i < pixels.length; i++) {
            if (symbol[i] > 240) expect(pixels[i], greaterThan(210));
            if (base[i] < 240 || pixels[i] > 10) continue;
            final point = Offset(
              (i % width).toDouble(),
              (i ~/ width).toDouble(),
            );
            expect(
              ink.any((p) => (p - point).distance <= 1.25 * scale),
              isTrue,
              reason: 'Too much lock removed at $point for $scheme $trust',
            );
            gap++;
          }
          expect(gap, greaterThan(0), reason: '$scheme $trust');
        }
      }
    }
  });

  test('Megolm distinguishes a decrypted message from a missing key', () {
    const encrypted = MessageSecurity.encrypted(EncryptionScheme.megolm);
    const missingKey = MessageSecurity.failed(EncryptionScheme.megolm);
    expect(encrypted.label, 'OLM');
    expect(encrypted.icon, Icons.lock_outline);
    expect(missingKey.icon, Icons.error_outline);
  });
}

class _MarkOnly extends CustomPainter {
  const _MarkOnly(this.mark);
  final TrustMark mark;
  @override
  void paint(Canvas canvas, Size size) =>
      mark.paint(canvas, size.shortestSide, Colors.white);

  @override
  bool shouldRepaint(_MarkOnly oldDelegate) => mark != oldDelegate.mark;
}
