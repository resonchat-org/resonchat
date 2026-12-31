# ResonChat documentation

The English site starts with the [Introduction](src/content/docs/index.mdx),
[Quickstart](src/content/docs/getting-started/quickstart.mdx) and
[User guide](src/content/docs/getting-started/user-guide.mdx).

- [Development](src/content/docs/development/index.mdx) · [Architecture](src/content/docs/development/architecture.mdx) · [Messaging and protocols](src/content/docs/development/messaging.mdx) · [Encryption](src/content/docs/development/encryption.mdx) · [Design system](src/content/docs/development/design.mdx) · [UI](src/content/docs/development/ui.mdx) · [Testing and releases](src/content/docs/development/testing.mdx)
- [Code reference](src/content/docs/reference/code.mdx) · [PQ-OMEMO2 by monocles](src/content/docs/reference/protocols/pq-omemo.mdx) · [Peer Translation](src/content/docs/reference/protocols/peertrans.mdx) · [Licensing](src/content/docs/reference/licensing.mdx)

## Run locally

Use Node.js 24 and pnpm 12.4.2. From the repository root, run

```sh
cd docs
pnpm install --frozen-lockfile
pnpm dev
```

Open the local URL printed by Astro, including the `/resonchat/` path.
Run `pnpm build` to generate the static site and Pagefind search index in
`dist/`. Use `pnpm preview` to test the production build and search.

## Add a page

Write English MDX under `src/content/docs/`. Use `getting-started/` for
user tasks, `development/` for contributor guides and system design, and
`reference/` for specifications and lookup material. Starlight discovers
pages within each group. Use lowercase names with hyphens and set
`sidebar.order` in increments of ten.

```yaml
---
title: Managing accounts
description: Add an account and choose which accounts stay connected.
sidebar:
  order: 30
---
```

Start the body with a short introduction. The title supplies the H1.
Use H2 and H3 for the page outline. Link to other pages using relative
URLs with a trailing slash so links work under the GitHub Pages base path.
Use the built-in Starlight components for steps, tabs and warnings.
For flowcharts, follow the `Diagram` example in the Introduction. Supply
Mermaid text and an accessible label. The build renders an inline SVG.

## Document Dart code

Follow [Effective Dart](https://dart.dev/effective-dart/documentation).
Start a `///` comment with a one-sentence summary. After a blank line, explain
ownership, side effects, failure behavior or a return value when the signature
alone leaves them unclear. Use square brackets for identifiers in scope.
Keep shared behavior on the interface and implementation-specific details
on the adapter.

```dart
/// Returns the database owned by the active session for [id].
///
/// The hub closes it on disable. Callers must not close it themselves.
AccountDatabase database(String id) => _active[id]!.db;
```

## Regenerate and check

The generated reference is included in the checkout so readers and site
authors can build without Flutter. To refresh it, use Dart 3.14 and Python 3.9+
for the checks. From `docs/` run

```sh
(cd tools/generate_reference && dart pub get --enforce-lockfile)
pnpm reference
pnpm check
```

The generator reads Dart syntax trees under `app/lib/`. Its two lists select
entry points and shared contracts. It extracts the first documentation paragraph
and follows class names in `extends` and `implements` clauses through abstract
bases. Keep contract names unique and one concrete implementation per adapter.
When extending the selection, update the generator and source comments together.
Never edit `reference/code.mdx` directly.

`pnpm check` compares the generated page against source, builds the site and
checks the sidebar, anchors, assets and repository source links offline.

## GitHub Pages

The [documentation workflow](../.github/workflows/docs.yml) builds and deploys
the site from the release tag when a GitHub Release is published. A manual
run deploys the selected branch or tag. Set the repository's Pages source
to GitHub Actions. The project site uses the `/resonchat/` prefix.
