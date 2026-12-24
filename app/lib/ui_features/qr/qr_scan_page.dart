// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations `QrCodeScanningActivity` — camera QR → raw payload. The
// caller treats the result like a tapped message link ([activateMessageLink]).
// Desktop (Gajim) has no scanner; only Android / iOS show an entry point.

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

import 'package:material_ui/material_ui.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';

/// Camera QR scan is offered on phone/tablet builds only (not desktop/web).
bool get supportsQrScan {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
}

/// Full-screen scanner. Pops with the first non-empty QR payload, or null.
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  final _viewKey = GlobalKey();
  StreamSubscription<Barcode>? _scans;
  bool _handled = false;
  bool _permissionDenied = false;

  void _listen(QRViewController controller) {
    _scans?.cancel();
    _scans = controller.scannedDataStream.listen((barcode) {
      final value = barcode.code?.trim() ?? '';
      if (!mounted ||
          _handled ||
          value.isEmpty ||
          barcode.format != BarcodeFormat.qrcode ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      _handled = true;
      DesktopWindows.finish(context, value);
    });
  }

  @override
  void dispose() {
    _scans?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    return Scaffold(
      appBar: DesktopWindows.isTaskRoot(context)
          ? null
          : AppBar(title: Text(l10n.scanQrCode)),
      body: _permissionDenied
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.qrScanCameraDenied,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: tg.textSecondary),
                ),
              ),
            )
          : QRView(
              key: _viewKey,
              formatsAllowed: const [BarcodeFormat.qrcode],
              onQRViewCreated: _listen,
              onPermissionSet: (_, granted) {
                if (!granted && mounted) {
                  setState(() => _permissionDenied = true);
                }
              },
            ),
    );
  }
}
