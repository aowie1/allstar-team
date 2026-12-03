# Changelog

Versions follow [semver](https://semver.org). Breaking changes are a major bump (0.x: minor): renamed or removed agents or commands, and changes to the output spec in `docs/output-formats.md` that consumers parse. Process: [Releasing](README.md#releasing).

## [Unreleased]

## [0.4.2] - 2026-12-03

First tagged release. Pin consumers to `v0.4.2`.

### Changed
- `review-dispatcher` carries the Held-line grammar and SHA rule as a synced block, so host projects without `docs/` still have both rules. Text moved verbatim; no grammar or vocabulary change.

### Added
- Release process: `scripts/release.sh`, this changelog, and the README "Releasing" section.
