# allstar-team

A team of specialist agents to build quickly and accurately and ship secure and robust code.

Portable Claude Code agent roles. Stack-neutral: each agent reads the host project's `CLAUDE.md`, `AGENTS.md`, README and ADRs for conventions instead of hardcoding them.

## Agents

**Specialists**

| Agent | Model | Role |
|---|---|---|
| `code-reviewer` | opus | Bugs, security, type safety, local conventions in a diff |
| `alignment-reviewer` | opus | Scope, roadmap, architecture and naming fit |
| `principal-engineer` | opus | Technical gate on an issue before implementation |
| `qa-specialist` | sonnet | Tests, flaky-test root causes, load scenarios |
| `test-quality-reviewer` | opus | Whether a diff's tests would catch a regression in the changed code (read-only) |
| `documentation-specialist` | sonnet | PRDs, TRDs, ADRs, runbooks, CLAUDE.md |
| `system-design-architect` | opus | System design and architecture review |
| `security-specialist` | opus | Threat models and security review (read-only) |

**Orchestration**

| Agent | Model | Role |
|---|---|---|
| `engineering-pm` | opus | Triage, readiness gate, dispatch, dual-review flow, status reports, owner-decision tracking |
| `review-dispatcher` | opus | Triages a PR, runs the right reviewers in parallel, posts findings, keeps a living tracker, drives the fix loop |
| `pr-contributor` | opus | Unblocks a PR: merge conflicts, red gates, review feedback; pushes minimal fixes to the PR branch |

## Commands

| Command | What it does |
|---|---|
| `/allstar-team:work [focus]` | `engineering-pm` picks and dispatches the next unblocked, ready tasks |
| `/allstar-team:review-pr <n> [--review-only] [--confirm-fix] [--fix <sha7>]` | `review-dispatcher` reviews a PR; fixes it via `pr-contributor` unless `--review-only`. `--confirm-fix` posts the reviews but holds the fix until you confirm; `--fix <sha7>` resumes a held fix if the head is still `<sha7>`. Fix mode and `--fix` need the plugin install plus `jq`; copied agents run review-only. Fixes run only on your own PR: on anyone else's, every fix path is refused with `only the PR author may apply fixes` and `--confirm-fix` holds nothing |
| `/allstar-team:implement-fixes <n> [--dry-run] [--min-priority p0\|p1\|p2\|p3] [--skip <reviewer:Fn,...> --reason "<text>"]` | `review-dispatcher` applies the posted review findings you choose to your PR via `pr-contributor`, after read-only checks in `scripts/trusted-findings.sh` (trusted comments only, head unchanged since review, not a fork, round cap). Only the PR author may apply (`only the PR author may apply fixes`); anyone may `--dry-run`. Needs the plugin installed, not copied agents. Then `/allstar-team:review-pr <n> --review-only` |
| `/allstar-team:status [standup\|eod\|focus]` | `engineering-pm` writes a status report |

## How the flow fits together

```
issue ─▶ engineering-pm (triage) ─▶ principal-engineer (review) ─▶ ready
      ─▶ implementer pushes branch ─▶ code-reviewer + alignment-reviewer (+ risk reviewers)
      ─▶ PR ─▶ review-dispatcher ─▶ reviewers in parallel ─▶ verdicts
           └─ conflicts / red CI / changes requested ─▶ pr-contributor ─▶ re-review
      ─▶ READY TO MERGE (a human merges)
```

Nothing here approves or merges a PR. Owner decisions (new dependency, auth model, schema, payments, de-scoping) stop the workflow and are surfaced for a human.

## Consistent output, tunable detail

Every agent answers in the same shape: verdict or result first, numbered findings (`F1`, `F2`), then next steps. Reviewers share one review template and the verdicts `APPROVE | CHANGES | BLOCK`; PR comments carry a marker and the reviewed SHA.

Turn detail up or down with `.claude/allstar-team.yml` (copy [`allstar-team.example.yml`](allstar-team.example.yml)):

```yaml
output:
  verbosity: standard        # terse | standard | detailed
  surfaces: { session: standard, github: terse }   # where the output lands
  agents: { code-reviewer: detailed }              # per agent, also under /review-pr and /work
```

Orchestrators pass dispatched agents only the run's command flags and the surface; each agent applies its own `agents.<name>` entry, and an orchestrator's entry governs only its own output.

Set `min_priority: p1` to list only P0 (Critical) and P1 (High) findings; the rest are counted, not hidden silently, and verdicts still reflect them. Or per run: `/allstar-team:review-pr 42 --verbosity terse --min-priority p1`. Critical and High findings, owner decisions and the reviewed SHA are shown at every level; `p0` (hide High too) applies only to session output, never to PR comments. Settings and the project playbook (`.claude/allstar-team.md`, or its `CLAUDE.md` fallback) come from the base branch's committed copy, so a PR cannot change how it is reviewed or handled. Full spec: [`docs/output-formats.md`](docs/output-formats.md). After editing a shared block, run `scripts/check-output-contract.sh`.

## Project playbook

Agents are stack-neutral, but every project runs its tracker differently: which labels mean what, what goes in a sprint, where follow-ups are parented. Write that down once in `.claude/allstar-team.md` (copy [`allstar-team.example.md`](allstar-team.example.md)) and `engineering-pm`, `review-dispatcher`, `principal-engineer` and `pr-contributor` follow it literally: exact label names, no invented labels or parents, `Playbook gap` reported instead of guessing. A rule per ticket type, for example:

```markdown
### Review follow-up
- **File when:** a finding is Medium or above and not fixed in the PR. Low stays in the PR comment.
- **Labels:** `backend`, the repo label, `review-follow-up`. Never `launch-dec15`.
- **Placement:** backlog only, no sprint, unassigned. **Parent:** by area (table).
- **Links:** ticket to PR.
```

Best practices, precedence rules and a worked example: [`docs/project-playbook.md`](docs/project-playbook.md).

## Install

Via marketplace (from the pushed repo):

```
/plugin marketplace add aowie1/allstar-team
/plugin install allstar-team@allstar-team
```

Pin to a stable release instead of tracking `main`, by adding the marketplace at a tag (or a full commit SHA) in the consuming repo's or org's settings:

```json
{ "source": "github", "repo": "aowie1/allstar-team", "ref": "v0.4.1" }
```

Move the pin by changing `ref`. Never pin to `main` or another branch.

Local, for development:

```
claude --plugin-dir /path/to/allstar-team
```

Or copy `agents/*.md` and `commands/*.md` into a project's `.claude/`. Copied agents run **review-only**: fix mode, `--fix <sha7>` and `/allstar-team:implement-fixes` need the plugin install (they run the plugin's own `scripts/`) plus `jq`. Copy `allstar-team.example.yml` to `.claude/allstar-team.yml` to tune output, and `allstar-team.example.md` to `.claude/allstar-team.md` to describe your ticket process.

## Releasing

Trunk-based: `main` is the only long-lived branch and stays releasable. A release is a semver tag on `main`; there is no `develop` or release branch.

1. Release PR: set `version` in `.claude-plugin/plugin.json`, rename `## [Unreleased]` in `CHANGELOG.md` to `## [X.Y.Z] - YYYY-MM-DD` and add a fresh `## [Unreleased]`. Claude Code only delivers an update when `version` changes, so never tag without the bump.
2. After it merges, from a checkout of `origin/main`: `bash scripts/release.sh X.Y.Z`. It checks the tree, the manifest version, the CHANGELOG section and both check scripts, then creates the annotated tag `vX.Y.Z`.
3. `git push origin vX.Y.Z` (or pass `--push`), then `gh release create vX.Y.Z --notes-from-tag`.

Use `X.Y.Z-rc.N` for a candidate one consuming repo can try first. Tags are never moved or deleted; protect `v*` in the repo's tag rules. Add a `release/N.x` branch only when a consumer is stuck on an old major and needs a backport.

## Per-project setup

See [`PROJECT_TEMPLATE.md`](PROJECT_TEMPLATE.md): a short block to paste into the host project's `CLAUDE.md` covering stack, quality gates, docs locations, labels, invariants and owner-decision rules.

## Requirements

- `gh`, `git` and `jq` on the `PATH`. The fix paths run read-only checks in `scripts/trusted-findings.sh` and `scripts/check-fix-scope.sh` (bash with `gh`, `jq` and `git`).
- The orchestration agents use the `gh` CLI with the active account. Reads are enough for review; writes are needed for posting comments and for `pr-contributor` to push to PR branches.
- The orchestrators dispatch other agents. If your Claude Code session does not let subagents spawn subagents, they stop after planning and return the roster and prompts for the main session to run.
- Implementers (frontend, backend, database, infra) are stack-specific and not included. Add your own in the project's `.claude/agents/`; `engineering-pm` routes to them when present and falls back to `general-purpose`.
