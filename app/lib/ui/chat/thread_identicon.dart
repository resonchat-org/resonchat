// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Github-style 5×5 identicon for message thread ids (monocles thread_identicon).

import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:cryptography/cryptography.dart';

import 'package:resonchat/account/account_color.dart';

/// Stable color for [threadId] (XEP-0392-ish hash via [accountAccent]).
Color threadIdenticonColor(String threadId) => accountAccent(threadId);

/// SHA-1 first 4 bytes as int32 (monocles `UIHelper.identiconHash`).
Future<int> threadIdenticonHash(String threadId) async {
  final digest = await Sha1().hash(utf8.encode(threadId));
  final b = digest.bytes;
  return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
}

/// Sync hash for paint (FNV of threadId) when async SHA-1 is unavailable.
int threadIdenticonHashSync(String threadId) {
  var hash = 0x811c9dc5;
  for (final u in threadId.codeUnits) {
    hash ^= u;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

/// 5×5 mirrored Github identicon for [threadId].
class ThreadIdenticon extends StatelessWidget {
  const ThreadIdenticon({
    super.key,
    required this.threadId,
    this.size = 18,
    this.locked = false,
  });

  final String threadId;
  final double size;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    if (threadId.isEmpty) return SizedBox(width: size, height: size);
    final color = threadIdenticonColor(threadId);
    final hash = threadIdenticonHashSync(threadId);
    return SizedBox(
      width: locked ? size + 12 : size,
      height: size,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(
            size: Size(size, size),
            painter: _GithubIdenticonPainter(hash: hash, color: color),
          ),
          if (locked) ...[
            const SizedBox(width: 2),
            Icon(Icons.lock, size: size * 0.7, color: color),
          ],
        ],
      ),
    );
  }
}

class _GithubIdenticonPainter extends CustomPainter {
  _GithubIdenticonPainter({required this.hash, required this.color});

  final int hash;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final cell = size.width / 5;
    var bits = hash;
    for (var y = 0; y < 5; y++) {
      for (var x = 0; x < 3; x++) {
        final on = (bits & 1) == 1;
        bits >>= 1;
        if (!on) continue;
        final mirrorX = 4 - x;
        canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), paint);
        if (mirrorX != x) {
          canvas.drawRect(
            Rect.fromLTWH(mirrorX * cell, y * cell, cell, cell),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GithubIdenticonPainter oldDelegate) =>
      oldDelegate.hash != hash || oldDelegate.color != color;
}
