# AGENTS.md

ResonChat is a Flutter chat client for XMPP and Matrix. This file is the entry
point for coding agents. Keep changes surgical, follow the existing structure,
and verify before reporting completion.

## Read first

- [Design system](docs/src/content/docs/development/design.mdx): Material 3
  Expressive color, surfaces, typography, shape, icons, motion, interaction and
  non-goals. Required for any theme or shared UI change.
- [User interface](docs/src/content/docs/development/ui.mdx): layout,
  responsive breakpoints, shared controls, localization and branding.
- [Architecture](docs/src/content/docs/development/architecture.mdx): account
  lifetimes, protocol boundaries, Riverpod state and persistence.
- [Development guide](docs/src/content/docs/development/index.mdx): toolchain
  setup, code generation and first build.
- [Testing and releases](docs/src/content/docs/development/testing.mdx): test
  layout, checks and platform packaging.

## Safety and repository scope

- **Never run `git push` or publish any repository without explicit user
  confirmation for that push.** This applies to ResonChat and to every
  reference checkout.
- `reference/` and `others/` are local ignored references. Read them if asked,
  but never commit them, push them or copy code from them without checking
  license compatibility and attribution.
- Do not overwrite or discard user changes. If local work conflicts with a
  requested sync, confirm before destructive operations.
- Keep secrets, account credentials and personal paths out of commits, logs and
  documentation.

## Toolchain and commands

The project-local Flutter SDK is `.tooling/flutter/bin` (currently Flutter
3.50.x / Dart 3.13.x). From the repository root:

```bash
export PATH="$PWD/.tooling/flutter/bin:$PATH"
cd app
flutter pub get
python3 tool/generate_emoji.py
dart run build_runner build        # after model/database schema changes
dart format --output=none --set-exit-if-changed lib test integration_test tool
dart analyze lib test integration_test tool
flutter test --no-pub
```

- Never hand-edit generated files (`*.g.dart`, `*.freezed.dart`,
  `lib/l10n/generated/*`, emoji catalogue).
- `flutter build linux --debug` and other platform builds use the app's normal
  Flutter commands. Local Linux builds may need a temporary `rustup` shim when
  the host has `cargo`/`rustc` but no `rustup`; clean up shims after building.
- Documentation lives under `docs/`. Build/check it with `cd docs && pnpm check`
  when dependencies are available.

## Code boundaries

- Features live under `app/lib/ui_features/<feature>/`; shared layout,
  navigation, theme and windows live under `app/lib/ui_core/`. Keep protocol
  code (`protocols/xmpp/`, `protocols/matrix/`) free of Flutter imports.
- Views do not touch protocol or database APIs directly. Go through view
  models, providers, `AccountHub` and domain services.
- Shared Material 3 Expressive primitives live in
  `app/lib/ui_features/expressive.dart`; theme tokens live in
  `app/lib/ui_core/theme/theme.dart` and `motion.dart`. Reuse them instead of
  creating a second design system or one-off styling.
- Every source file starts with:
  `// Copyright (C) 2026 ResonChat contributors.`
  `// SPDX-License-Identifier: AGPL-3.0-or-later`
- Keep tests mirrored under `app/test/<area>/` and add regression coverage for
  behavior you change.

## Material 3 Expressive rules (short form)

Read `docs/src/content/docs/development/design.mdx` for the full rules.

- Use `package:material_ui/material_ui.dart` and Material widgets with the
  ResonChat theme. Do not add Liquid Glass, glassmorphism, decorative blur,
  gradients, iOS superellipse corners, UIKit detents or custom icon engines.
- Read colors from `Theme.of(context).colorScheme` and semantic theme
  extensions; no hard-coded hex values in feature widgets. Use tonal surfaces
  and color roles to communicate hierarchy and state, never decoration.
- **Minimize visual load; use bubbles with judgment.** Separate functional
  regions (navigation rail/sidebar, list pane, content pane) with continuous
  tonal background layers (`surface`, `surfaceContainerLow`, `surfaceContainer`
  and related roles), not nested rounded cards. The desktop/tablet workspace
  rail uses the shared inverse-rounded shell (tonal outer rail/shell + rounded
  content panel so its left corners form the concave arc); chat/contact lists
  and their rows stay flat and edge-to-edge, with full-width hover/selected
  states. Never wrap each row in a rounded bubble card or add per-row
  margins/shadows. Reserve cards/bubbles for discrete,
  self-contained content or temporary surfaces (dialogs, sheets, media,
  grouped settings, composer, message bubbles) where the container helps
  grouping or interaction. Do not stack card inside card or turn every screen
  into cards. Fewer containers, borders and shadows; hierarchy comes from
  background contrast, spacing and typography.
- **No FAB layouts.** Do not use `FloatingActionButton` for page actions. Put
  primary actions in the app bar/header or as an inline tonal button; keep
  secondary actions in the overflow menu.
- Keep the FlClash-style floating mobile bottom navigation dock
  (`app/lib/ui_features/home/navigation_dock.dart`); reuse it for mobile tabs
  instead of replacing it with a flat bar.
- Mobile chat follows Nagram's interaction model: capsule header/pinned/date/
  composer surfaces, tap header to open the profile, chat-list long press enters
  multi-select action mode, swipe reveals the configured single action, and the
  page-down control returns to the previous reading position after jumps.
- Use Material typography roles / shared text styles, not raw `fontSize` or
  `fontWeight` in screens. Support text scaling up to 130%.
- Use shared shape tokens and Material rounded shapes; do not invent radii or
  shadows per screen.
- Icons use Material Icons / Material Symbols consistently, with tooltips or
  semantic labels on icon buttons.
- UI transitions use `package:animations` components (`SharedAxisTransition`,
  `FadeThroughTransition`, `FadeScaleTransition`, `PageTransitionSwitcher`)
  via `ui_core/theme/motion.dart`; do not hand-roll route, menu, tab or overlay
  transition stacks. Keep `Md3Motion` springs for interactive physics such as
  the navigation dock. Honor `MediaQuery.disableAnimations`, keep animations
  interruptible and never use a spatial spring on opacity.
- Dialogs are for short confirmations or single-value prompts; multi-field
  forms use a page or bottom sheet. Keep scrims, keyboard insets, focus return
  and 48 dp touch targets working.
- Keep rebuild scopes narrow, use slivers/`ListView.builder` for long lists,
  and avoid full-screen blur, `saveLayer` or heavy shadows in scrolling content.
- Verify shared UI changes in light and dark themes, phone and desktop widths,
  and the largest text scale. Test behavior and reduced-motion end states, not
  animation intermediate frames.

## Before reporting done

- Run formatting, analysis and the tests that cover the change (or the full
  `flutter test --no-pub` suite for shared/documentation-wide changes).
- State exactly which commands passed and which were skipped because a
  toolchain or dependency was unavailable.
- Do not commit, push or open a pull request unless the user asks.
