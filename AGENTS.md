# Instructions for agents working in this repo

This repo is a Claude Code plugin consumed by other orgs. They pin a version and read `CHANGELOG.md` to decide whether to bump. Keep it accurate.

## Changelog rule

Every change that alters what a consumer gets must add a line to `## [Unreleased]` in `CHANGELOG.md` **in the same PR as the change**. Do not leave it for release time. Never edit a released `## [X.Y.Z]` section except to fix a factual error.

Needs an entry:
- Add, remove or rename an agent, command or file under `agents/` or `commands/`.
- Change an agent's behavior: role or scope, model, tools, verdict/output format, what it will or will not do, what it reads or posts.
- Change a command's arguments or behavior.
- Change the output spec in `docs/output-formats.md` that consumers parse.
- Change a script that agents or commands run (`scripts/trusted-findings.sh`, `scripts/check-fix-scope.sh`).
- Change `PROJECT_TEMPLATE.md` (consumers must re-sync their `CLAUDE.md`).
- Change a requirement (CLI, permissions, subagent spawning).

No entry needed: typo fixes, wording that does not change behavior, README-only edits, maintainer-only scripts (`release.sh`, `check-output-contract.sh`, `check-trusted-findings-bash.sh`, `test-require-worktree.sh`, `sync-output-blocks.py`), repo-internal files such as this one and `CLAUDE.md`.

### Format

Under `## [Unreleased]`, group under `### Added`, `### Changed`, `### Deprecated`, `### Removed`, `### Fixed`, `### Security` (omit empty ones). Add `### Upgrade notes` when needed (below).

- One bullet per change. Lead with the agent or command name in backticks.
- Write from the consumer's view: what behaves differently, not which lines moved. "`code-reviewer` now flags unpinned dependencies", not "edit code-reviewer.md".
- Mark breaking changes with a `**Breaking:**` prefix and say what to do about it.
- Do not link PR numbers or commit hashes as a substitute for description.

### Upgrade notes

Add `### Upgrade notes` whenever a consumer must act or could be surprised: new requirement, renamed command, changed output format, template changes to re-sync, changed default model or tool access. If nothing is needed, say "No action needed." only when the release is more than a trivial fix.

## Versioning

Semver, pre-1.0 rules while the major is `0`:

| Bump | When |
|---|---|
| patch (`0.4.2` → `0.4.3`) | Fixes and wording that tighten behavior without changing roles, commands or outputs. |
| minor (`0.4.2` → `0.5.0`) | New agents or commands, new behavior, **and any breaking change** (pre-1.0). |
| major | Reserved for 1.0 and after: breaking changes. |

Breaking = a consumer's existing workflow, prompts, `CLAUDE.md` block or automation stops working or produces different output shape: rename or removal of an agent or command, changed verdict format, a change to the output spec in `docs/output-formats.md` that consumers parse, new required permission or tool.

## Releasing

Only when the owner asks. Do not bump versions on ordinary feature work. Follow [README: Releasing](README.md#releasing); `scripts/release.sh` runs the pre-tag checks listed there. Push the tag only when the owner asks, even mid-release.

## Reviewing

When reviewing a diff here, flag a consumer-visible change with no `[Unreleased]` entry, and any entry that describes implementation instead of consumer impact.
