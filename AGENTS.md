# Instructions for agents working in this repo

This repo is a Claude Code plugin consumed by other orgs. They pin a version and read the changelog to decide whether to bump. Keep it accurate.

## Changelog layout

- `CHANGELOG.md`: short index. Holds `## Unreleased` (entries for the next release) and a table with one row per release.
- `changelog/X.Y.Z.md`: one file per released version, with the full entry and upgrade notes.

**Read only what the task needs.** Adding an entry: read `CHANGELOG.md` only (it is small), never `changelog/`. Upgrade questions: read just the version files in the range. Never load every version file.

## Changelog rule

Every change that alters what a consumer gets must add a line to `## Unreleased` in `CHANGELOG.md` **in the same commit/PR as the change**. Do not leave it for release time. Never edit a released `changelog/X.Y.Z.md` except to fix a factual error.

Needs an entry:
- Add, remove or rename an agent, command or file under `agents/` or `commands/`.
- Change an agent's behavior: role or scope, model, tools, verdict/output format, what it will or will not do, what it reads or posts.
- Change a command's arguments or behavior.
- Change `PROJECT_TEMPLATE.md` (consumers must re-sync their `CLAUDE.md`).
- Change a requirement (CLI, permissions, subagent spawning).

No entry needed: typo fixes, wording that does not change behavior, README-only edits, `scripts/`, repo-internal files.

### Format

Under `## Unreleased`, group under `### Added`, `### Changed`, `### Deprecated`, `### Removed`, `### Fixed`, `### Security` (omit empty ones). Add `### Upgrade notes` (see below) when needed. Released files use the same groups as `##` headings.

- One bullet per change. Lead with the agent or command name in backticks.
- Write from the consumer's view: what behaves differently, not which lines moved. "`code-reviewer` now flags unpinned dependencies", not "edit code-reviewer.md".
- Mark breaking changes with a `**Breaking:**` prefix and say what to do about it.
- Do not link PR numbers or commit hashes as a substitute for description.

### Upgrade notes

Add an `### Upgrade notes` section under a release whenever a consumer must act or could be surprised: new requirement, renamed command, changed output format, template changes to re-sync, changed default model or tool access. If nothing is needed, say "No action needed." only when the release is more than a trivial fix.

## Versioning

Semver, pre-1.0 rules while the major is `0`:

| Bump | When |
|---|---|
| patch (`0.2.0` → `0.2.1`) | Fixes and wording that tighten behavior without changing roles, commands or outputs. |
| minor (`0.2.0` → `0.3.0`) | New agents or commands, new behavior, **and any breaking change** (pre-1.0). |
| major | Reserved for 1.0 and after: breaking changes. |

Breaking = a consumer's existing workflow, prompts, `CLAUDE.md` block or automation stops working or produces different output shape: rename or removal of an agent or command, changed verdict format, new required permission or tool.

## Cutting a release

Only when the owner asks for a release. Do not bump versions on ordinary feature work.

1. Pick the bump from the `Unreleased` entries using the table above.
2. Create `changelog/X.Y.Z.md`: heading `# X.Y.Z - YYYY-MM-DD` (today's date), a one-sentence summary, a compare link to the previous version (`https://github.com/aowie1/allstar-team/compare/vPREV...vX.Y.Z`), then the `Unreleased` content with its `###` headings promoted to `##`. Model it on the newest existing file.
3. In `CHANGELOG.md`: empty `## Unreleased` (leave the heading) and add a row at the top of the releases table: version link, date, `yes`/`no` for breaking, one-line summary.
4. Set `"version"` in `.claude-plugin/plugin.json` to `X.Y.Z`. Update its `description` if the roster changed. Keep the README agent and command tables in sync.
5. Confirm they agree: `plugin.json` version, the new `changelog/X.Y.Z.md` filename and heading, the table row.
6. Commit as `chore: release vX.Y.Z`. Tag `vX.Y.Z` only if the owner asks; pushing a tag is outward-facing.

If `## Unreleased` is empty, there is nothing to release; say so instead of bumping.

## Reviewing

When reviewing a diff here, flag a consumer-visible change with no `Unreleased` entry, and any entry that describes implementation instead of consumer impact.
