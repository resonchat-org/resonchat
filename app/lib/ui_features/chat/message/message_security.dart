// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';

extension SchemePresentation on EncryptionScheme {
  IconData get icon => switch (this) {
    EncryptionScheme.plaintext => Icons.lock_open_outlined,
    EncryptionScheme.omemo || EncryptionScheme.megolm => Icons.lock_outline,
    EncryptionScheme.pqOmemo => Icons.lock,
    EncryptionScheme.unknown => Icons.error_outline,
  };

  String localizedDescription(AppLocalizations l10n) => switch (this) {
    EncryptionScheme.plaintext => l10n.trackDescriptionNone,
    EncryptionScheme.omemo => l10n.trackDescriptionStandard,
    EncryptionScheme.pqOmemo => l10n.trackDescriptionPq,
    EncryptionScheme.megolm => l10n.matrixEncrypted,
    EncryptionScheme.unknown => l10n.unableToDecrypt,
  };

  /// Leading phrase of [localizedDescription] (before the em dash), for
  /// compact UI such as the chat AppBar subtitle.
  String localizedShortLabel(AppLocalizations l10n) {
    final full = localizedDescription(l10n);
    final i = full.indexOf('—');
    return i > 0 ? full.substring(0, i).trim() : full;
  }
}

extension MessageSecurityPresentation on MessageSecurity {
  IconData get icon => decryptionFailed ? Icons.error_outline : scheme.icon;

  TrustMark? get trustMark => decryptionFailed
      ? null
      : switch (trust) {
          null => null,
          FingerprintTrust.verified => TrustMark.check,
          FingerprintTrust.undecided ||
          FingerprintTrust.blind => TrustMark.question,
          FingerprintTrust.untrusted => TrustMark.cross,
        };

  String tooltip(AppLocalizations l10n) {
    if (decryptionFailed) return l10n.unableToDecrypt;
    final name = scheme.localizedShortLabel(l10n);
    final trustLabel = switch (trust) {
      null => null,
      FingerprintTrust.verified => l10n.fingerprintTrustVerified,
      FingerprintTrust.blind => l10n.fingerprintTrustBlind,
      FingerprintTrust.undecided => l10n.fingerprintTrustUndecided,
      FingerprintTrust.untrusted => l10n.fingerprintTrustUntrusted,
    };
    return trustLabel == null ? name : '$name — $trustLabel';
  }
}

/// Centerlines in a 10 by 10 square. Ink and clearance follow the same path.
enum TrustMark {
  check,
  question,
  cross;

  Path _path() => switch (this) {
    check =>
      Path()
        ..moveTo(1.4, 5.2)
        ..lineTo(3.9, 7.6)
        ..lineTo(8.7, 2.4),
    cross =>
      Path()
        ..moveTo(2, 2)
        ..lineTo(8, 8)
        ..moveTo(8, 2)
        ..lineTo(2, 8),
    question =>
      Path()
        ..moveTo(2.8, 3)
        ..cubicTo(3, .5, 7.4, .5, 7.4, 3.1)
        ..cubicTo(7.4, 4.8, 5, 4.6, 5, 6.2)
        ..moveTo(5, 8.8)
        ..lineTo(5, 8.85),
  };

  void paint(Canvas canvas, double extent, Color color) {
    final path = _path();
    final scale = extent / 10;
    canvas.save();
    canvas.scale(scale);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    const width = 1.65;
    // Clear 0.75 dp on each side. Text renderers can blend the whole glyph
    // atlas rectangle, so both passes use the vector strokes directly.
    canvas.drawPath(
      path,
      pen
        ..blendMode = BlendMode.clear
        ..strokeWidth = width + 1.5 / scale,
    );
    canvas.drawPath(
      path,
      pen
        ..blendMode = BlendMode.srcOver
        ..color = color
        ..strokeWidth = width,
    );
    canvas.restore();
  }
}

/// Both lock variants use the same cutout and mark, including over media.
class MessageSecurityIcon extends StatelessWidget {
  const MessageSecurityIcon(
    this.security, {
    super.key,
    required this.size,
    required this.color,
  });

  final MessageSecurity security;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final mark = security.trustMark;
    if (mark == null) return Icon(security.icon, size: size, color: color);
    return CustomPaint(
      size: Size.square(size),
      painter: _MarkedLock(security.icon, mark, color),
    );
  }
}

class _MarkedLock extends CustomPainter {
  const _MarkedLock(this.lock, this.mark, this.color);

  final IconData lock;
  final TrustMark mark;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final extent = size.shortestSide;
    final base = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(lock.codePoint),
        style: TextStyle(
          inherit: false,
          fontFamily: lock.fontFamily,
          package: lock.fontPackage,
          fontSize: extent,
          height: 1,
          color: color,
        ),
      ),
    )..layout();
    canvas.saveLayer(Offset.zero & size, Paint());
    base.paint(canvas, Offset.zero);
    base.dispose();
    final badgeSize = extent * .56;
    canvas.translate(size.width - badgeSize, size.height - badgeSize);
    mark.paint(canvas, badgeSize, color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkedLock oldDelegate) =>
      oldDelegate.lock != lock ||
      oldDelegate.mark != mark ||
      oldDelegate.color != color;
}
