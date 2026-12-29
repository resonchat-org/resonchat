---
name: Flutter
description: Flutter/Dart engineering workflow for this repository — architecture, commands, testing, Material 3 Expressive theming and animation, and platform pitfalls.
---

# Flutter Skill (project-local)

Use this skill for any Flutter/Dart work in ResonChat (`app/`, `vendor/` forks).
It is installed only for this repository (`.opencode/skills/flutter/SKILL.md`).
The repository entry point is `AGENTS.md`; the full UI rules are in
`docs/src/content/docs/development/design.mdx`.

## Toolchain

```bash
export PATH="$PWD/.tooling/flutter/bin:$PATH"
cd app
flutter pub get
python3 tool/generate_emoji.py
dart run build_runner build            # after drift/model changes
dart format --output=none --set-exit-if-changed lib test integration_test tool
dart analyze lib test integration_test tool
flutter test --no-pub
```

Versions: Flutter 3.50.x / Dart 3.13.x, Material 3 Expressive via
`package:material_ui/material_ui.dart`, Riverpod 2.x, Drift 2.x.
Generated files: `lib/persistence/*.g.dart`, `lib/l10n/generated/*`,
`lib/ui_features/chat/emoji/generated/emoji_catalogue.dart` — never hand-edit.

## Repository rules

- Never run `git push` or publish a repository unless the user explicitly asks
  for that push. `reference/` and `others/` are ignored local references; never
  commit, push or copy from them without license review.
- Feature-first MVVM under `app/lib/ui_features/<feature>/`; shared layout,
  navigation, theme and windows under `app/lib/ui_core/`.
- Views never touch protocol/DB directly; go through view models, providers,
  `AccountHub` and domain callbacks.
- Keep `protocols/xmpp/` and `protocols/matrix/` free of Flutter imports so they
  remain unit-testable.
- Every source file starts with:
  `// Copyright (C) 2026 ResonChat contributors.`
  `// SPDX-License-Identifier: AGPL-3.0-or-later`
- Tests mirror features under `app/test/<area>/`; add regression coverage in
  the package owning the behavior.

## Material 3 Expressive

Follow `docs/src/content/docs/development/design.mdx`.

- Colors: `Theme.of(context).colorScheme` roles (`surface`,
  `surfaceContainer*`, `primary`, `secondaryContainer`, `tertiary`,
  `error`/`errorContainer`). No hard-coded hex in feature widgets. Existing
  `AppColors`/`AppTextStyles` are legacy compatibility extensions; new work
  uses Material scheme roles and semantic text styles.
- Typography: `Theme.of(context).textTheme` and shared `AppTextStyles`; no
  one-off `fontSize`/`fontWeight` in screens. Support text scaling up to 130%.
- Shape: shared `AppDimens` / component themes in `ui_core/theme/theme.dart`;
  Material rounded shapes only, no iOS superellipse corners or arbitrary
  per-screen radii.
- Motion: use `app/lib/ui_core/theme/motion.dart` (`Md3Motion`): spatial springs
  for movement/size/shape (350/500/650 ms), critically damped effects springs
  for opacity/color (150/250/400 ms). Use `motionDuration` / `motionCurve` to
  honor `MediaQuery.disableAnimations`; never use spatial springs on opacity.
- Reuse `app/lib/ui_features/expressive.dart` (`ExpressiveScaffold`,
  `ExpressiveCard`, `ExpressiveGroup`, `ExpressiveTile`, `ExpressiveEmptyState`,
  `ExpressiveEntrance`, etc.) and Material widgets before adding new visuals.
- No Liquid Glass, glassmorphism, decorative blur/gradients/glow, UIKit sheet
  detents or custom icon engines. Use one Material icon family; icon buttons
  need tooltips/semantic labels.
- Dialogs are for short confirmations/single-value prompts; multi-field forms
  use a page or bottom sheet. Keep scrims, keyboard insets and focus return.
- Performance: narrow rebuild scopes (`ConsumerWidget` + `select`),
  `RepaintBoundary` around complex bubbles/avatars/chrome, `ListView.builder` /
  slivers for long lists, avoid full-screen blur/`saveLayer`/heavy shadows.
- Verify shared UI changes in light and dark themes, phone and desktop widths,
  and the largest text scale. Test behavior/reduced-motion end states, not
  intermediate animation frames.

## UI/animation workflow

- Prefer Material widgets and shared primitives; use `CustomPainter`/implicit
  animations only when the component needs it (`AnimatedContainer`,
  `AnimatedSwitcher`, `TweenAnimationBuilder`, `Hero`, `AnimatedSize`,
  `MotionCollapse`).
- `ListView.builder` + stable keys; keep rebuilds narrow and avoid work in
  `build` that depends on scroll or every media-query inset change.
- Golden/widget tests for gestures, semantics, focus and reduced motion; run
  `flutter test --no-pub test/ui_core test/ui_features` for fast iteration.

## Pitfalls in this repo

- Do not add emoji font fallback to mixed text (Noto Color Emoji digits are
  wide); use `emojiTextStyle` only for emoji-only strings.
- Web uses conditional imports (`*_io.dart` / `*_web.dart` / `*_stub.dart`);
  never import `dart:io` directly in shared code.
- Drift schema changes need a migration + regenerated `.g.dart`; bump
  `schema_version.dart`.
- `flutter_rust_bridge` / `omemo_pq` builds Rust on native; keep pure-Dart
  tests injectable so they don't require the hook.
- In `lib/l10n/lang/en.arb` / `zh.arb`, braces like `{z}` are ICU
  placeholders; escape/avoid literal braces or add placeholder metadata, then
  run `flutter gen-l10n`.
- New user prefs live in `PrefsDatabase` key/value helpers; never read
  `appPrefs` from widgets in tests without a fallback `try/catch`.
- Submodules live in `vendor/`; commit pointer bumps separately from app
  changes.
- Local Linux builds may need a temporary `rustup` shim when only
  `cargo`/`rustc` are installed; remove the shim after building.
