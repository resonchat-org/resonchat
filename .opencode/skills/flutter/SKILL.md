---
name: Flutter
description: Flutter/Dart engineering workflow for this repository — architecture, commands, testing, theming, animation and platform pitfalls.
---

# Flutter Skill (project-local)

Use this skill for any Flutter/Dart work in ResonChat (`app/`, `vendor/` forks).
It is installed only for this repository (`.opencode/skills/flutter/SKILL.md`).

## Toolchain

```bash
export PATH="$PWD/.tooling/flutter/bin:$PATH"
cd app
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # after drift table changes
dart format --output=none --set-exit-if-changed lib test integration_test tool
dart analyze lib test integration_test tool
flutter test
```

Versions: Flutter 3.47.x / Dart 3.13.x, Material 3, Riverpod 2.x, Drift 2.x.
Generated files: `database.g.dart`, `prefs_database.g.dart`, `l10n/generated/*` — never hand-edit.

## Architecture rules

- Feature-first MVVM: View `ui_features/<feature>/*_page.dart`, ViewModel `*_viewmodel.dart` (Riverpod `Notifier`), cross-feature read models in `state/providers.dart`.
- Views never touch protocol/DB directly; use `AccountHub`, providers, ViewModel callbacks.
- Every source file starts with `// Copyright (C) 2026 ResonChat contributors.` and `// SPDX-License-Identifier: AGPL-3.0-or-later`.
- Keep protocols (`protocols/xmpp`, `protocols/matrix`) free of Flutter imports so they remain unit-testable.
- Tests mirror features under `app/test/<area>/`; regression tests belong in the package owning the behavior.

## Theming / MD3E

- Colours come from `Theme.of(context).colorScheme` (Material 3 dynamic/Monet via `dynamic_color` + `AppThemeTokens.fromMaterialYou(scheme.harmonized())`) and `AppColors`/`XColors` extensions in `ui_core/theme/theme.dart`. No hard-coded hex in widgets; use `colorScheme.*` / `AppColors.of(context)`.
- Typography via `Theme.of(context).textTheme`; shapes via `CardTheme`/`ShapeTheme` tokens. Follow MD3 Expressive: tonal surfaces, large rounded shapes, spring-ish easing.
- Motion: use `ui_core/theme/motion.dart` constants (`kMotionFast` 140ms, `kMotionBase` 220ms, `kMotionSlow` 320ms, standard curves) and respect `MediaQuery.disableAnimations`.

## UI/Animation workflow

- Build with `CustomPainter`/implicit animations first; prefer `AnimatedContainer`, `AnimatedSwitcher`, `TweenAnimationBuilder`, `Hero`, `AnimatedSize`/`MotionCollapse`.
- Profile jank: keep rebuild scopes narrow (`ConsumerWidget`, `select`), use `RepaintBoundary` around complex bubbles/avatars, `ListView.builder` + `itemExtent`/prototypeItem where possible.
- Golden/widget tests for gestures and semantics; run `flutter test test/ui_core test/ui_features` for fast iteration.

## Pitfalls in this repo

- Do not add emoji font fallback to mixed text (Noto Color Emoji digits are wide); use `emojiTextStyle` only for emoji-only strings.
- Web uses conditional imports (`*_io.dart` / `*_web.dart` / `*_stub.dart`); never import `dart:io` directly in shared code.
- Drift schema changes need a migration + regenerated `.g.dart`; bump `schema_version.dart`.
- `flutter_rust_bridge` / `omemo_pq` builds Rust on native; keep pure-Dart tests injectable so they don't require the hook.
- In `lib/l10n/app_*.arb`, braces like `{z}` are ICU placeholders; escape/avoid literal braces or add placeholder metadata, then run `flutter gen-l10n`.
- New user prefs live in `PrefsDatabase` key/value helpers; never read `appPrefs` from widgets in tests without a fallback `try/catch`.
- Submodules live in `vendor/`; commit pointer bumps separately from app changes.
