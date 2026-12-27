# Repository instructions

**Agents MUST NOT modify AGENTS.md without discussing each proposed change directly with the user and receiving explicit approval for each one. Automatic or implied approval is invalid. Omit obvious or redundant guidance and link to the relevant docs for details.**

## Design and ownership

- Fix root causes. Trace the affected flow and check similar implementations before adding exceptions, delays or compensating logic.
- Compare XMPP, Matrix and related views. Extract shared logic and components first when responsibilities and behavior match. Similar syntax alone does not justify an abstraction.
- Give each state and rule one source of truth. Validate at the appropriate boundary so downstream code can rely on the result.
- Keep refactoring focused on the task. Move or rename code to clarify ownership and extract named operations even when they add lines.
- Avoid redundant requests, repeated computation and full rebuilds for local changes. Build long lists lazily.
- Implement XEPs in `vendor/moxxmpp` or the upstream library that owns the standard. Keep wire formats and protocol rules there. ResonChat policies, storage choices and UI behavior belong in the app.
- Keep protocol code Flutter-free. Views access protocols and storage through view models, providers or domain services.
- Maintain backward compatibility with stable `0.x.0` app releases and any builds explicitly requested by the user. Skip other development builds. Always preserve protocol compliance and interoperability with other clients.

## UI consistency

- Read the Material 3 [design system](docs/src/content/docs/development/design.mdx) before changing themes or shared components. Follow the [UI guide](docs/src/content/docs/development/ui.mdx) for all UI changes.
- Compare related screens side by side. Match placement, order and interactions. Keep picker tabs on the same edge and use icons consistently within a group.
- Make visual emphasis reflect task priority. Reserve strong contrast for primary actions and important states. Group related controls with spacing and subtle tonal surfaces. Use dividers only where grouping remains unclear.

## Testing

- Add regression tests for behavior changes. Mirror `app/lib/` under `app/test/`. Cover each shared rule once, then test distinct failure modes, protocol differences and integration boundaries.
- During development, run checks relevant to the change. For changes under `docs/`, run `cd docs && pnpm check`.
- For small, localized changes, run only the affected Flutter tests locally, including before committing. [GitHub Actions](.github/workflows/ci.yml) runs the full suite for code changes on pull requests and pushes to `main`.
- For shared UI, check light and dark themes, phone and desktop widths, 130% text scaling and reduced motion.

## Before every commit

Run this full checklist only when the user explicitly requests a commit or a pre-commit check. During development, run checks relevant to the change.

- Review the full diff. Merge duplicate logic across protocols and components, remove obsolete paths and check regression coverage.
- Run `./scripts/format.sh` from the repository root. For each changed Dart submodule, also run `./scripts/format.sh vendor/<repository>` and its [CI checks](.github/workflows/ci.yml). Review the resulting diff.
- In `app/`, run `dart analyze lib test integration_test tool` and `flutter test --no-pub` with the affected test paths for small changes or the full suite for broader changes. All required local checks must pass before committing. Report any failure or blocked check.

## Repository safeguards

- Preserve user changes. Confirm before destructive syncs. Commit or open PRs only when asked. Each push or publication requires explicit confirmation.
- Read local references only when asked. Never commit or push them. Check licensing and attribution before reusing code.
- Keep secrets and personal paths out of logs and files.
- Use the existing copyright and SPDX header on new sources. Never hand-edit generated files.
