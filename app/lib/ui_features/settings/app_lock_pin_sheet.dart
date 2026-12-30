// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Set / confirm the app-lock PIN. Digits are 0–9A–F (16 board cells).

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/security/lock_method.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';

/// Returns the confirmed PIN, or null if cancelled.
Future<String?> showAppLockPinSheet(
  BuildContext context, {
  bool current = false,
}) {
  return showAdaptiveForm<String>(
    context: context,
    builder: (_) => _AppLockPinSheet(current),
  );
}

class _AppLockPinSheet extends StatefulWidget {
  const _AppLockPinSheet(this.current);
  final bool current;

  @override
  State<_AppLockPinSheet> createState() => _AppLockPinSheetState();
}

class _AppLockPinSheetState extends State<_AppLockPinSheet> {
  final _first = StringBuffer();
  final _second = StringBuffer();
  var _confirming = false;
  String? _error;

  String get _active =>
      (_confirming ? _second : _first).toString().toUpperCase();

  void _append(String symbol) {
    final buf = _confirming ? _second : _first;
    if (buf.length >= 16) return;
    setState(() {
      buf.write(symbol);
      _error = null;
    });
  }

  void _backspace() {
    final buf = _confirming ? _second : _first;
    if (buf.isEmpty) return;
    setState(() {
      final s = buf.toString();
      buf
        ..clear()
        ..write(s.substring(0, s.length - 1));
      _error = null;
    });
  }

  void _nextOrFinish() {
    final l10n = context.l10n;
    if (!_confirming) {
      if (!isValidAppLockPin(_first.toString())) {
        setState(() => _error = l10n.appLockPinInvalid);
        return;
      }
      if (widget.current) {
        Navigator.of(context).pop(_active);
        return;
      }
      setState(() {
        _confirming = true;
        _error = null;
      });
      return;
    }
    if (_first.toString().toUpperCase() != _second.toString().toUpperCase()) {
      setState(() {
        _second.clear();
        _error = l10n.appLockPinMismatch;
      });
      return;
    }
    Navigator.of(context).pop(_first.toString().toUpperCase());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AdaptiveDialog(
      title: Text(
        widget.current
            ? l10n.appLockCurrent
            : _confirming
            ? l10n.appLockPinConfirm
            : l10n.appLockPinSet,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.appLockPinHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Text(
            _active.isEmpty ? '·' : '•' * _active.length,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 22,
              letterSpacing: 4,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 12),
          for (var row = 0; row < 4; row++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  for (var col = 0; col < 4; col++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: FilledButton.tonal(
                          onPressed: () => _append(pinSymbolAt(row, col)),
                          child: Text(pinSymbolAt(row, col)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        IconButton(
          tooltip: l10n.deleteAction,
          onPressed: _backspace,
          icon: const Icon(Icons.backspace_outlined),
        ),
        FilledButton(
          onPressed: _nextOrFinish,
          child: Text(_confirming ? l10n.save : l10n.nextAction),
        ),
      ],
    );
  }
}
