// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations `BarcodeProvider.create2dBarcodeBitmap`: QR, error
// correction L, UTF-8. Quiet zone is ZXing's default margin of 4 modules.
// Modules stay black on white so the code scans in either theme.

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';

class AccountQrCode extends StatelessWidget {
  const AccountQrCode({super.key, required this.data, this.size});

  final String data;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final side = size ?? (DesktopWindows.isTaskRoot(context) ? 160.0 : 220.0);
    return Semantics(
      label: context.l10n.qrCode,
      child: CustomPaint(size: Size.square(side), painter: _QrPainter(data)),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data)
    : image = QrImage(
        QrCode(
          payload: QrPayload.fromString(data),
          errorCorrectLevel: QrErrorCorrectLevel.low,
        ),
      );

  final String data;
  final QrImage image;

  static const _quietZone = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final modules = image.moduleCount + _quietZone * 2;
    final module = size.shortestSide / modules;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    final ink = Paint()..color = const Color(0xFF000000);
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (!image.isDark(y, x)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (x + _quietZone) * module,
            (y + _quietZone) * module,
            module,
            module,
          ),
          ink,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.data != data;
}
