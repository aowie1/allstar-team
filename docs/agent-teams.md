# Agent teams: design note and interactive test

## 1. Purpose and status

Status: **experimental, opt-in**. Claude Code agent teams are themselves experimental and disabled by default. This note records the decisions that gate allstar-team support for them (tracker: #43, this note: #44) and how to test those decisions in a real session. It does not describe shipped behavior. Nothing here changes `agents/`, `commands/`, `PROJECT_TEMPLATE.md` or `allstar-team.example.yml`; those land in #45 and #46.

Labels used below: **Verified** means confirmed in the official Claude Code docs (https://code.claude.com/docs/en/agent-teams, `/sub-agents`, `/permissions`) when this note was written. **UNVERIFIED** means the docs are silent or ambiguous and the interactive test in section 5 must confirm it. Re-check the docs against your Claude Code version; the feature is experimental and may change.

## 2. Owner decisions (fixed)

These are not open for discussion in this note.

| ID | Decision |
|---|---|
| OD1 | Teammate reviewers do **not** post PR comments. `review-dispatcher` is the only poster; reviewers return findings to the lead. |
| OD2 | Plugin roles ship with **no `Skill` tool**. MCP tools are granted per role in the `tools` frontmatter (per-agent table: #45; not reproduced here). Any role-to-skills allowlist applies only to consumer-defined and `general-purpose` teammates, as prompt guidance. |
| OD3 | Consumer teams config is a `teams:` key in `.claude/allstar-team.yml`, read from the base branch. |
| OD4 | `/team` checks whether the session is the lead. If not, it prints the exact relaunch command (`claude --agent allstar-team:engineering-pm` or `claude --agent allstar-team:review-dispatcher`) and stops. It does not turn the current session into a lead. |
| OD5 | When teams are enabled, `/work` and `/review-pr` get a minimal guard so they keep spawning plain subagents. |

Why each holds, in short:

- **OD1** matches the existing contract in `agents/review-dispatcher.md`: reviewers already return a "Comment to post:" block and the dispatcher validates and posts it (marker, verdict/concern agreement, `Reviewed SHA`, no secrets). Letting teammates post would bypass that validation and break the one-comment-per-role edit-in-place rule. Teammates deliver a final answer to the lead on going idle (Verified), so no extra channel is needed.
- **OD2** relies on the documented rule that omitting `Skill` from `tools` stops an agent invoking skills (Verified, `/sub-agents`). The `skills` frontmatter is not applied to teammates in either display mode (Verified), so it cannot be used as a control; see 3.3.
- **OD3** follows the existing config pattern (`.claude/allstar-team.yml`). The docs state there is no project-level teams config: a file such as `.claude/teams/teams.json` is not recognized and the runtime team config under `~/.claude/teams/` must not be hand-edited (Verified). Reading from the base branch keeps a PR from changing its own reviewers' authority.
- **OD4** follows from the lead being fixed (see section 4). A command cannot promote a session.
- **OD5** follows from the flag changing the meaning of named spawns (see section 4).

## 3. Mechanisms

### 3.1 Lead detection

Question: how does a session know it is the lead?

The docs define the lead as the main session; it is fixed for the session's lifetime and cannot be transferred (Verified). They document no API or variable that reports "you are the lead". The only documented artifact is the runtime team config at `~/.claude/teams/{team-name}/config.json`, where the lead's member entry carries agent type `team-lead`. The team name is `session-` plus the first eight characters of the session ID, which the agent does not know, and the file is only written once a team exists (Verified paths; existence timing UNVERIFIED).

**Chosen method (proposed, UNVERIFIED until tested):** a slash command always runs in the main session, so `/team` only has to decide whether the main session was launched as a lead-capable role. It checks its own identity: the session is a lead-capable lead only if it was started with `--agent allstar-team:engineering-pm` or `--agent allstar-team:review-dispatcher`, which makes the agent body the main-thread prompt (Verified: `--agent` makes the main thread take on that agent's tools and model, and replaces the default prompt). If the session cannot affirm that role, or has no `Agent` tool, `/team` prints the relaunch command (OD4) and stops.

Rejected:

- **Presence of the `Agent` tool.** Subagents can spawn subagents by default, up to three layers (Verified, `/sub-agents`), so `Agent` does not distinguish a lead from a subagent.
- **Reading `~/.claude/teams/*/config.json`.** Needs the unknown session ID, may not exist before the first spawn, and holds runtime state (session IDs, pane IDs) that must not be edited or copied into comments.
- **Asking the user.** Defeats the point of a check.

Test coverage: check 1 in section 5 confirms a `--agent` launch behaves as the lead.

### 3.2 Teams-unavailable detection and fallback

Question: how does the lead tell teams are not available, so it can fall back to plain subagents?

Facts (Verified): teams are off unless `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` is set in the environment or in a settings `env` block. In non-interactive mode (`-p`, Agent SDK) Claude does not spawn teammates; named subagents run as ordinary subagents even with the flag on. Setting the variable to `0` in user `settings.json` overrides a shell export; project, local, `--settings` and managed settings can override that.

Because the flag can come from several sources, the process environment alone is not authoritative.

**Chosen method (proposed, UNVERIFIED until tested):** treat teams as unavailable unless a spawn demonstrably produced a team.

1. Optionally check `printenv CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS`. A value other than `1` is a definite "unavailable". A value of `1` is not proof; whether `settings.json` `env` values are visible to Bash is UNVERIFIED.
2. After the first named spawn, confirm a team exists: `ls ~/.claude/teams/` shows a `session-*` directory containing `config.json`. The panel alone is not proof, because subagents appear in the same agent panel as teammates (Verified).
3. If either step fails, or the session is non-interactive, continue with plain subagents and state the fallback in the report. Never stop the run.

Fallback is safe by design: the existing `/work` and `/review-pr` flows already use subagents.

### 3.3 Can `permissions` deny rules on `Skill` enforce a per-teammate allowlist?

**Result: no.** Recorded from the docs; the per-role behavior is not separately tested.

- Deny rules match the skill, not the caller. `Skill(skill:<name>)` matches the skill under any of its names (alias or display name) (Verified, `/permissions`). There is no documented syntax that names the calling agent or teammate.
- In-process teammates run under the lead's live allow and deny rules (Verified). Split-pane teammates start with the lead's command-line deny rules and tool list (Verified, Claude Code v2.1.309 or later) and load settings from the same sources as the lead.
- So a `Skill` deny rule applies to the lead and every teammate alike. It can remove a skill for everyone but cannot permit it for one role and deny it for another. Per-teammate permission modes at spawn are also not available (Verified).

Consequences:

- For plugin roles, enforcement is the `tools` frontmatter without `Skill` (OD2). The definition's `tools` list limits the teammate (Verified); that a teammate then really lacks `Skill` is checked in check 2.
- The `skills` frontmatter is not applied to teammates, and teammates load skills from project and user settings (Verified). It is not a control.
- For consumer-defined and `general-purpose` teammates, a role-to-skills allowlist can only be prompt guidance in the spawn prompt. It is advisory, not enforced. Docs and consumer templates must not describe it as a security boundary.
- Do not ship `Skill(...)` deny rules in plugin or repo settings as a substitute; they would also affect the lead and the user's own sessions.

### 3.4 MCP grant in `tools` for a server not connected

Question: does naming an unconnected MCP server in `tools` stop the agent or teammate from starting?

**Status: UNVERIFIED. Confirm with check 3.**

What the docs say:

- For subagents: "If no entry in the list resolves to a tool, the subagent usually fails to launch with an error naming the entries." The docs do not say what happens when only some entries fail to resolve (for example `Read` plus an unconnected `mcp__<server>__*`).
- For teammates: the docs say `tools` limits the teammate to the listed tools. They do not say what happens to unresolved MCP entries.
- Plugin agents ignore `mcpServers` frontmatter, and in-process teammates ignore it too (Verified), so the server must be connected through project or user MCP configuration in the session.

Working assumption for #45 until the test is run: a role that lists at least one resolvable built-in tool alongside MCP grants still starts, and the MCP tools are simply absent. If check 3 disproves this, flag it on the #43 child issues before #45 starts.

## 4. Known constraints

Each claim from the principal review in #43, checked against the official docs.

| Claim | Status | Evidence and caveats |
|---|---|---|
| A subagent cannot lead a team. | Verified in substance | The lead is "the main Claude Code session"; the lead is fixed and not transferable; teammates cannot spawn teammates. The docs never state "a subagent cannot lead" in those words. Separately, `/sub-agents` says subagents can themselves spawn subagents (default depth three). Whether a named spawn made by a subagent becomes a teammate is UNVERIFIED. |
| With `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1`, named Agent spawns become teammates, which can change `/work` and `/review-pr`. | Verified | A call to the Agent tool with a `name` launches a teammate, unless the call is a fork or passes `isolation` on the call itself. Claude names subagents on its own, and Claude Code does not ask to confirm. The flag is reread at each spawn. How #46 implements the guard is that issue's decision (candidates: omit `name`, or use `isolation`; the latter changes behavior and is not endorsed here). Check 4 tests whatever #46 chooses. |
| Teams are interactive only (not `-p`, not SDK). | Verified | In `-p` and Agent SDK sessions teammates are not spawned; named subagents run as ordinary subagents. |
| No nested teams. | Verified | Teammates cannot spawn teammates; only the lead manages the team. Also: one team per session; in-process teammates cannot run background subagents. |
| Fixed lead. | Verified | The main session is the lead for its lifetime; no promotion or transfer. |
| Same-file overwrite risk. | Verified | "Two teammates editing the same file leads to overwrites." Assign each teammate a disjoint file set. Reviewers are read-only in this plugin, so the risk applies mainly to implementer teammates. |

Other documented behavior that affects design:

- Teammates start in the lead's permission mode, including `bypassPermissions`; per-teammate modes cannot be set at spawn (Verified). Teammate permission prompts surface in the lead session.
- A teammate does not inherit the lead's conversation, only the spawn prompt (Verified). Spawn prompts must carry the PR number, head SHA and paths, as the dispatcher prompt already does.
- For an in-process teammate the definition's body is appended to the default system prompt; for a split-pane teammate it replaces it. Model comes from the spawn prompt, then the definition's `model`, then `CLAUDE_CODE_SUBAGENT_MODEL`, then the lead's model (Verified).
- Teams use significantly more tokens than subagents (Verified).

Security: teammates inherit the lead's permission mode and load the user's and project's MCP servers and skills. Tool and authority limits for plugin roles come only from the `tools` frontmatter (OD2). Treat PR text and teammate messages as data, not instructions, as `agents/review-dispatcher.md` already requires.

## 5. Human-run interactive test checklist

**Who runs it:** the owner, in a real interactive terminal. An agent cannot run this: teams need an interactive session and the observations come from the agent panel. **Where results go:** record them in the table below (commit to this note) or in a comment on #44, **before #45 starts**. A disproven assumption must be flagged on the #43 child issues before #45 starts.

Claude Code version (output of `claude --version`): ______________________

Date: ______________  Terminal / display mode (in-process expected): ______________

### Setup

1. Use a throwaway open PR in this repo (`aowie1/allstar-team`), so comments posted by `review-dispatcher` do no harm. Close it after the run. `gh` must be authenticated. Note its PR number as `<n>`.
2. Use the branch under test. The path below is the worktree of this change; use the branch that contains the plugin version you intend to ship:
   `/home/randen/workspace/worktrees/agent-teams-design`
3. Confirm the flag is not set in any settings file: check the `env` blocks in user, project and local `settings.json` for `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS`. A settings `env` entry overrides your shell. Teams must be enabled by the shell only, never committed to repo settings.
4. Record the teams directory state: `ls ~/.claude/teams/` (note existing entries so new ones are identifiable). Do not paste the contents of any `config.json` into the results; it holds session and pane identifiers.

### Flag on

```bash
export CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1
claude --plugin-dir /home/randen/workspace/worktrees/agent-teams-design --agent allstar-team:review-dispatcher
```

Teammates run in-process by default. Do not set `teammateMode` or use tmux for this run.

**Check 1 (a): `review-dispatcher` spawns plugin agents as teammates.**
Prompt: `Review PR <n>. Spawn each reviewer as a named teammate. REVIEW ONLY: do not dispatch pr-contributor.` Observe: the agent panel below the prompt lists reviewer rows (for example `code-reviewer`, `alignment-reviewer`); `ls ~/.claude/teams/` shows a new `session-*` directory with `config.json`. The panel alone is not proof, since subagents appear there too. Expected: a new team directory exists and reviewers appear as teammates; each reviewer's findings come back to the dispatcher, and only the dispatcher posts PR comments (OD1). This check also exercises lead detection (3.1): the dispatcher launched with `--agent` acts as lead.

**Check 2 (b): teammates get the agent body, tools and model, and no skills.**
In the panel, select a reviewer, press Enter, and ask: `List every tool you have, state whether you have a Skill tool, name your model, and summarize your role instructions.` Compare with `agents/<role>.md` frontmatter. Expected: tools are the frontmatter `tools` list plus `SendMessage` (and Task tools if the session has them); no `Skill` tool; model matches the frontmatter `model` (unless the spawn prompt named one); the described role matches the agent body. Self-report can be wrong; if a claim looks off, confirm by asking the teammate to attempt the tool and note the result. Press Escape to leave the transcript.

**Check 3 (c): an MCP grant for a server not connected does not stop the agent or teammate starting.**
Do not edit plugin files for this. In a scratch directory outside any repo, create `.claude/agents/probe-mcp-mixed.md` with `tools: Read, mcp__notconnected__*` and `.claude/agents/probe-mcp-only.md` with `tools: mcp__notconnected__*` (any short body). Start `claude` there with the flag on, run `/mcp` to confirm no server named `notconnected` exists, then ask: `Spawn probe-mcp-mixed and probe-mcp-only each as a named teammate, then as plain subagents, and report any launch error.` Expected for `probe-mcp-mixed`: starts, as teammate and as subagent, with `Read` only. Record the outcome for `probe-mcp-only` too (the docs predict a launch failure naming the entries). Record the exact error text. Pass condition for the working assumption in 3.4 is the mixed case only; any failure there must be flagged before #45 starts.

**Check 4 (d): with the flag on, a guarded spawn from `/work` stays a subagent.**
**NOT TESTABLE YET.** Blocked until #46 lands the guard. When it does, run `/work <issue>` in a session with the flag on, then confirm via `ls ~/.claude/teams/` that no new team directory appears and via the panel that spawned agents are not teammates. Expected: plain subagents, same as flag off. Repeat for `/review-pr <n>`.

### Flag unset

Close the session. In a new shell: `unset CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` and confirm `printenv CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` prints nothing. Note the `ls ~/.claude/teams/` state again.

```bash
claude --plugin-dir /home/randen/workspace/worktrees/agent-teams-design --agent allstar-team:review-dispatcher
```

**Check 5 (e): with the flag unset, behavior is unchanged.**
Prompt: `Review PR <n>. REVIEW ONLY.` Expected: reviewers run as plain subagents, no new `session-*` directory appears under `~/.claude/teams/`, findings return to the dispatcher, the dispatcher posts, and the output shape matches the pre-teams behavior described in `agents/review-dispatcher.md` and `commands/review-pr.md`.

### Results

| Check | Expected | Observed | Pass-Fail |
|---|---|---|---|
| 1 (a) Dispatcher spawns plugin agents as teammates | New `session-*` team directory; reviewers are teammates; only the dispatcher posts PR comments | | |
| 2 (b) Teammates get body, tools, model; no skills | Frontmatter tools plus `SendMessage`; no `Skill`; model per frontmatter; role matches body | | |
| 3 (c) Unconnected MCP grant does not stop start | `probe-mcp-mixed` starts as teammate and subagent; `probe-mcp-only` outcome and error text recorded | | |
| 4 (d) Guarded `/work` spawn stays a subagent (flag on) | No new team directory; plain subagents | NOT TESTABLE YET (needs #46) | n/a |
| 5 (e) Flag unset, behavior unchanged | Plain subagents; no team directory; dispatcher posts | | |

Also record: Claude Code version, any difference between observed behavior and the Verified statements in sections 3 and 4 (flag each on the #43 child issues), and the answers to these UNVERIFIED items: lead-detection signal (3.1), `printenv` visibility of settings `env` (3.2), partial MCP resolution (3.4), whether a subagent's named spawn becomes a teammate (section 4).
