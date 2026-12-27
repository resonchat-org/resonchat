# Repository instructions

**Agents MUST discuss each proposed change to AGENTS.md with the user and obtain explicit approval for each before editing.** Keep instructions concise and link to details.

## Design principles

- Keep equivalent tasks consistent across XMPP, Matrix, platforms, modules, screens and entry points. This includes APIs, naming, data models, ownership, lifecycle, persistence, caching, errors, feature availability, navigation and feedback. Differences need a concrete reason beyond existing precedent.
- Fix root causes. Keep refactoring focused and share code when responsibilities and behavior match.
- Implement XEPs in `vendor/moxxmpp` or the upstream library that owns the standard. Keep app policy, storage and UI in ResonChat. Keep protocol code Flutter-free. Views use view models, providers or domain services.
- Preserve protocol compliance, interoperability and compatibility with stable `0.x.0` releases and explicitly requested builds. Skip other development builds.
- Give each rule and state one source of truth. Validate at boundaries. Define cache lifetimes and preserve valid data through failures and partial updates unless correctness or security requires otherwise.
- Avoid duplicate requests, repeated work and full rebuilds for local changes. Build long lists lazily.
- Match navigation depth, grouping, control placement, icons and interactions for comparable tasks. Keep picker tabs on the same edge. Use spacing and subtle tones for groups, strong contrast for priorities and dividers only where needed.

## Mandatory checks

Keep checks proportional to the change. Reuse valid findings and test results. Repeat checks only when subsequent changes or new evidence could affect their outcome.

### Before and during implementation

- Understand the affected flow and compare relevant counterparts.
- If a change introduces or leaves a clear, relevant inconsistency, explain the trade-offs and ask whether to align the related implementations unless the user has already decided.
- Follow the [UI guide](docs/src/content/docs/development/ui.mdx) for UI changes. Read the [design system](docs/src/content/docs/development/design.mdx) before changing themes or shared components.
- Add regression tests for behavior changes. Mirror `app/lib/` under `app/test/`. Cover shared rules once and distinct failure modes separately.
- Run targeted checks as needed. For `docs/` changes, run `cd docs && pnpm check`.

### Before completing a task

- Confirm the requested scope is covered and no related entry points were overlooked.
- For shared UI changes, verify affected layouts and interactions across relevant themes, screen sizes and accessibility settings.
- Report unresolved issues and failed or blocked checks.

### Before every commit

Run this checklist only when the user explicitly requests a commit or pre-commit check.

- Review the combined diff for consistency, duplicate logic, obsolete paths and missing regression coverage.
- Run `./scripts/format.sh` from the repository root. For each changed Dart submodule, also run `./scripts/format.sh vendor/<repository>` and its [CI checks](.github/workflows/ci.yml). Review the resulting diff.
- Review changed code and affected callers for potential bugs, edge cases, regressions and unintended changes to existing behavior.
- In `app/`, run `dart analyze lib test integration_test tool` and `flutter test --no-pub` with the affected test paths for small changes or the full suite for broader changes. All required local checks must pass before committing.

### Repository safeguards

- Preserve user changes. Confirm before destructive syncs. Commit or open PRs only when asked. Each push or publication requires explicit confirmation.
- Read local references only when asked. Never commit or push them. Check licensing and attribution before reusing code.
- Keep secrets and personal paths out of logs and files.
- Use the existing copyright and SPDX header on new sources. Never hand-edit generated files.
