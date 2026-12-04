# Changelog

What changes in each `allstar-team` release, for people deciding whether to bump the version their org uses. Versioning rules are in [`AGENTS.md`](AGENTS.md); the version in [`.claude-plugin/plugin.json`](.claude-plugin/plugin.json) is the source of truth.

This file is an index. Each release has its own file in [`changelog/`](changelog/) with the full entry and upgrade notes. **Upgrading from X to Y: read only the files for versions after X up to Y**, newest first. Do not read older ones.

Maintaining agents: add entries to `## Unreleased` below and read nothing else. See `AGENTS.md`.

## Unreleased

## Releases

| Version | Date | Breaking | Summary |
|---|---|---|---|
| [0.2.0](changelog/0.2.0.md) | 2026-11-24 | no | Orchestration layer: `engineering-pm`, `review-dispatcher`, `pr-contributor`, three commands, `PROJECT_TEMPLATE.md` |
| [0.1.0](changelog/0.1.0.md) | 2026-11-24 | n/a | Initial release: seven portable specialist agents |
