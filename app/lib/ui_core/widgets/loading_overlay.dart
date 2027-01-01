// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

/// Modal loading state that centers a loading indicator over the page.
class LoadingOverlay extends StatelessWidget {
  const LoadingOverlay({super.key, required this.semanticsLabel});

  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return PopScope(
      canPop: false,
      child: AbsorbPointer(
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: scheme.scrim.withValues(alpha: 0.32)),
            ),
            Center(
              child: Semantics(
                liveRegion: true,
                container: true,
                label: semanticsLabel,
                child: ExcludeSemantics(
                  child: LoadingIndicator.contained(
                    value: reduceMotion ? 0.35 : null,
                    constraints: const BoxConstraints.tightFor(
                      width: 64,
                      height: 64,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
