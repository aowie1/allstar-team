# Agent teams: design note and interactive test

## 1. Purpose and status

Status: **experimental, opt-in**. Claude Code agent teams are themselves experimental and disabled by default. This note records the decisions that gate allstar-team support for them (tracker: #43, this note: #44) and how to test those decisions in a real session. It does not describe shipped behavior. Nothing here changes `agents/`, `commands/`, `PROJECT_TEMPLATE.md` or `allstar-team.example.yml`; those land in #45 and #46, together with a new `hooks/hooks.json` (see OD6).

Labels used below: **Verified** means confirmed in the official Claude Code docs (https://code.claude.com/docs/en/agent-teams, `/sub-agents`, `/permissions`, `/hooks`) when this note was written. **UNVERIFIED** means the docs are silent or ambiguous and the interactive test in section 5 must confirm it. Re-check the docs against your Claude Code version; the feature is experimental and may change.

## 2. Owner decisions (fixed)

These are not open for discussion in this note.

| ID | Decision |
|---|---|
| OD1 | Teammate reviewers do **not** post PR comments. `review-dispatcher` is the only poster; reviewers return findings to the lead. **Advisory today:** every reviewer has Bash and the session's `gh` login, so a teammate can post or edit PR comments as the trusted account. OD1 is hardened (best-effort) only once the OD6 hook ships; see 3.5 for its limits. |
| OD2 | Plugin roles ship with **no `Skill` tool**. MCP tools are granted per role in the `tools` frontmatter (per-agent table: #45; not reproduced here). Any role-to-skills allowlist applies only to consumer-defined and `general-purpose` teammates, as prompt guidance. |
| OD3 | Consumer teams config is a `teams:` key in `.claude/allstar-team.yml`, read from the base branch. This protects that key only; see the OD3 note below for what a PR can still influence. |
| OD4 | `/team` checks whether the session is the lead. If not, it prints the exact relaunch command (`claude --agent allstar-team:engineering-pm` or `claude --agent allstar-team:review-dispatcher`) and stops. It does not turn the current session into a lead. |
| OD5 | When teams are enabled, `/work` and `/review-pr` get a minimal guard so they keep spawning plain subagents. |
| OD6 | Ship a plugin `PreToolUse` hook (`hooks/hooks.json`, new file, #45/#46 scope) that hardens (best-effort) OD1 and the skill limits by checking `agent_id` and `agent_type`. It **fails closed for teammate calls**: one retry on infrastructure failure, then deny; a deny is never retried. `/team` runs a startup self-test and refuses to start a team if the hook is not loaded and answering (session continues with plain subagents). A denied action ends that one action, not the review (no-trap rule). Needs a `CHANGELOG.md` entry and a consumer-visible upgrade note in #45/#46. Details and limits: 3.5. Tested by check 2b. |
| OD7 | `/team` **warns, does not refuse,** when the lead runs in `bypassPermissions` or `auto`. Users can start teams without allstar-team, so the plugin only controls sessions started through its own commands. |
| OD8 | `pr-contributor` is **never** a teammate. Two layers. **(D, policy)** `/team` never includes `allstar-team:pr-contributor` in a team; fix mode keeps the OD5 guard and spawns it as a plain subagent. **(C, hook backstop)** the OD6 hook denies `pr-contributor` spawns from any caller with `agent_id` set, so a teammate cannot create a writer. The hook cannot tell a lead's named spawn from a plain one (`name` visibility is UNVERIFIED, see 3.5), so D carries that case. Normal subagent use is unchanged. |
| OD9 | Fork PRs **may** be reviewed with teams, with the mitigations in section 4 (base-branch checkout, flag PRs touching `.claude/**`, `.mcp.json` or `CLAUDE.md` for `security-specialist`). |
| OD10 | Teammate Bash is **default-deny** with a read-only allowlist; Write and Edit are denied to reviewer teammates except under their own scratch path; teammates may not touch `~/.claude/teams/**` or `~/.claude/tasks/**`. Enforced by the OD6 hook; best-effort. Allowlist and limits: 3.5. |
| OD11 | `/team` runs **only when `teammateMode` is in-process**. Any other mode: `/team` refuses and says why. Split-pane behavior is out of scope until tested. |

Why each holds, in short:

- **OD1** matches the existing contract in `agents/review-dispatcher.md`: reviewers already return a "Comment to post:" block and the dispatcher validates and posts it (marker, verdict/concern agreement, `Reviewed SHA`, no secrets). Letting teammates post would bypass that validation and break the one-comment-per-role edit-in-place rule. Teammates deliver a final answer to the lead on going idle (Verified), so no extra channel is needed. Until the OD6 hook ships this is a convention, not a control; once it ships it is best-effort (3.5).
- **OD2** relies on the documented rule that omitting `Skill` from `tools` stops an agent invoking skills (Verified, `/sub-agents`). That stops skill invocation only: a teammate with `Read` or `Bash` can still read skill files and run their scripts. The `skills` frontmatter is not applied to teammates in either display mode (Verified), so it cannot be used as a control; see 3.3.
- **OD3** follows the existing config pattern (`.claude/allstar-team.yml`). The docs state there is no project-level teams config: a file such as `.claude/teams/teams.json` is not recognized and the runtime team config under `~/.claude/teams/` must not be hand-edited (Verified). Reading from the base branch keeps a PR from changing the `teams:` key. It does not protect anything else: teammates also load the working tree's `CLAUDE.md`, skills, `.mcp.json`, settings and project-scope `.claude/agents/` definitions, and a project-scope definition can shadow a plugin role of the same bare name (shadowing precedence UNVERIFIED). Mitigations are in section 4.
- **OD4** follows from the lead being fixed (see section 4). A command cannot promote a session.
- **OD6 to OD11** record the security-review follow-ups; see 3.5 and section 4 (Security) for the rationale. OD11 exists because hook behavior for split-pane teammates is untested; refusing is cheaper than guessing.
- **OD5** follows from the flag changing the meaning of named spawns (see section 4).

## 3. Mechanisms

### 3.1 Lead detection

Question: how does a session know it is the lead?

The docs define the lead as the main session; it is fixed for the session's lifetime and cannot be transferred (Verified). They document no API or variable that reports "you are the lead". The only documented artifact is the runtime team config at `~/.claude/teams/{team-name}/config.json`, where the lead's member entry carries agent type `team-lead`. The team name is `session-` plus the first eight characters of the session ID, which the agent does not know. When the file appears is a docs conflict: the docs say the team config and task list are generated automatically at session startup, but other text implies a team exists only after a spawn. This note asserts neither; check 1 settles it (Verified paths; timing UNVERIFIED). `ls ~/.claude/teams/` also lists other sessions' teams, so any check must compare against a recorded baseline.

**Chosen method (proposed, UNVERIFIED until tested):** a slash command always runs in the main session, so `/team` only has to decide whether the main session was launched as a lead-capable role. It checks its own identity: the session is a lead-capable lead only if it was started with `--agent allstar-team:engineering-pm` or `--agent allstar-team:review-dispatcher`, which makes the agent body the main-thread prompt (Verified: `--agent` makes the main thread take on that agent's tools and model, and replaces the default prompt). If the session cannot affirm that role, or has no `Agent` tool, `/team` prints the relaunch command (OD4) and stops.

This check is advisory: the model reports its own role. The `agent_type` hook field is documented as present when the session uses `--agent` (Verified), so a hook could enforce it; that hook is part of the OD6 work (3.5). What `agent_type` carries for a teammate is UNVERIFIED.

Rejected:

- **Presence of the `Agent` tool.** Subagents can spawn subagents by default, up to three layers (Verified, `/sub-agents`), so `Agent` does not distinguish a lead from a subagent.
- **Reading `~/.claude/teams/*/config.json`.** Needs the unknown session ID, may or may not exist before the first spawn (docs conflict, see above), and holds runtime state (session IDs, pane IDs) that must not be edited or copied into comments.
- **Asking the user.** Defeats the point of a check.

Test coverage: check 1 in section 5 confirms a `--agent` launch behaves as the lead.

### 3.2 Teams-unavailable detection and fallback

Question: how does the lead tell teams are not available, so it can fall back to plain subagents?

Facts (Verified): teams are off unless `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` is set in the environment or in a settings `env` block. In non-interactive mode (`-p`, Agent SDK) Claude does not spawn teammates; named subagents run as ordinary subagents even with the flag on. Setting the variable to `0` in user `settings.json` overrides a shell export; project, local, `--settings` and managed settings can override that.

Because the flag can come from several sources, the process environment alone is not authoritative.

**Chosen method (proposed, UNVERIFIED until tested):** treat teams as unavailable unless a spawn demonstrably produced a team.

1. Optionally check `printenv CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS`. A value other than `1` is a definite "unavailable". A value of `1` is not proof; whether `settings.json` `env` values are visible to Bash is UNVERIFIED.
2. After the first named spawn, confirm a team exists: a `config.json` under `~/.claude/teams/` that is new relative to the recorded baseline and whose `members` list has a non-lead entry (read member names only, never IDs). A directory alone is not proof, since the config may be generated at session startup (docs conflict, see 3.1). The panel alone is not proof either, because subagents appear in the same agent panel as teammates (Verified).
3. If either step fails, or the session is non-interactive, continue with plain subagents and state the fallback in the report. Never stop the run.

Fallback is safe by design: the existing `/work` and `/review-pr` flows already use subagents.

### 3.3 Can `permissions` deny rules on `Skill` enforce a per-teammate allowlist?

**Result: no via permissions deny rules.** Recorded from the docs; the per-role behavior is not separately tested. The candidate enforcement is a plugin `PreToolUse` hook that checks `agent_id` and `agent_type` (OD6; UNVERIFIED until check 2b tests it; in-process only, OD11).

- Deny rules match the skill, not the caller. `Skill(skill:<name>)` matches the skill under any of its names (alias or display name) (Verified, `/permissions`). There is no documented syntax that names the calling agent or teammate.
- In-process teammates run under the lead's live allow and deny rules (Verified). Split-pane teammates (out of scope, OD11) start with the lead's command-line deny rules and tool list (Verified, Claude Code v2.1.309 or later) and load settings from the same sources as the lead.
- So a `Skill` deny rule applies to the lead and every teammate alike. It can remove a skill for everyone but cannot permit it for one role and deny it for another. Per-teammate permission modes at spawn are also not available (Verified).

Consequences:

- For plugin roles, enforcement is the `tools` frontmatter without `Skill` (OD2). The definition's `tools` list limits the teammate (Verified); that a teammate then really lacks `Skill` is checked in check 2. Removing `Skill` stops skill invocation only; a teammate with `Read` or `Bash` can still read skill files and run their scripts.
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

### 3.5 OD6 hook: identity, failure mode and teammate policy

The hook is a plugin `PreToolUse` hook (`hooks/hooks.json`, #45/#46). It is **best-effort hardening, not a security boundary**. Nothing in this section is shipped; it is the decided design, with the unconfirmed parts marked.

**What the docs say (`/hooks`).**

- Hooks from plugins also run inside subagents, and tool events there carry `agent_id` and `agent_type`. `agent_id` identifies "the subagent or in-process teammate" the hook fires in (Verified). `agent_type` is present when the session uses `--agent` or the hook fires inside a subagent (Verified).
- On `PreToolUse`, a timed-out hook does not block the call; it continues through the normal permission flow. A failure to start, an exit code other than 0 or 2, and invalid output are also non-blocking. Only exit 2 (or an explicit deny) blocks (Verified). So the default is fail open.
- `"onFailure": "block"` on a `command`, `http` or `mcp_tool` hook makes failure, including timeout, block the call; it requires Claude Code v2.1.295 or later (Verified in `/hooks`). It applies to every caller, not only teammates, and it does not retry. It therefore does not match the decided design below (teammate-only fail-closed, one retry). How #45 reconciles this is open (see Open items in 3.5).
- `disableAllHooks` turns off hooks; `allowManagedHooksOnly` (managed settings) blocks user, project, local and plugin hooks except plugins force-enabled in managed `enabledPlugins` (Verified).
- The Agent tool's hook input documents `prompt`, `description`, `subagent_type` and `model` (Verified). It does not document `name`. Whether `name` is visible to the hook is **UNVERIFIED**; check 2b must confirm. The hook therefore does **not** distinguish a lead's named spawn from a plain one; OD8 policy (D) carries that case.
- Whether a hook deny holds under `bypassPermissions`, `auto` and `acceptEdits` is **UNVERIFIED**: the docs do not address it for `PreToolUse`. Teammates inherit the lead's mode (Verified), so this decides whether OD6 is effective in the modes OD7 only warns about. Check 2b (ix) tests it.

**Identity rules.**

- Lead: the main session. `agent_id` is expected to be absent (UNVERIFIED; check 2b records it).
- Teammate: an Agent-spawned caller with `agent_id` set. If `agent_type` is absent or ambiguous, treat the caller as an untrusted teammate.
- Subagent: a plain `Agent` spawn without `name`. **Conflict to resolve in check 2b:** because `agent_id` is also set for plain subagents (above), `agent_id` alone does not separate a teammate from a subagent. The field that does is UNVERIFIED. Until it is confirmed, applying the teammate policy by `agent_id` would also hit plain subagents (for example `/work` implementers that need Bash), so the hook must not ship until 2b names the discriminator.
- All role names the hook compares are full names (`allstar-team:code-reviewer`, `allstar-team:pr-contributor`). A bare name is not trusted (project definitions can share bare names; OD3).

**Failure mode (fails closed for teammates).**

- Lead and subagent calls are unaffected by hook failure.
- Infrastructure failure (timeout, crash, missing `python3` or `jq`) gets exactly one retry, then denies. A deny decision is never retried.
- Because a `PreToolUse` timeout may fail open per the docs, the retry and the self-test are **mitigations, not guarantees**.
- Startup self-test: before starting a team, `/team` runs a probe that confirms the hook is loaded and answering. If the probe fails, `/team` refuses to start a team, says why, and the session continues with plain subagents. This also detects `disableAllHooks` and `allowManagedHooksOnly`. Residual risk: hooks disabled after the probe, or a hook that answers the probe but fails later.

**No-trap rule.** A denied action ends that one action, not the review. A teammate's required output is its final answer. Anything it is blocked from doing goes under a line `Needs from lead:` with the exact command; the lead performs the action. Every teammate can finish by reporting.

**Teammate Bash policy (OD10): default-deny.** This is an allowlist, not a block-list. Allowed (simple read-only commands only):

| Tool | Allowed |
|---|---|
| `git` | `diff`, `show`, `log`, `status`, `rev-parse`, `ls-files`, `blame`, `merge-base` |
| `gh` | `pr view`, `pr diff`, `pr checks`, `issue view`; `gh api` only with GET and no field flags (`-f`, `-F`, `--field`, `--raw-field`, `--input`) |
| other | `ls`, `rg`, `wc`, `jq` (read use only) |

Deny any command containing `;`, `&&`, `||`, `|`, a backtick, `$(`, `>` or `<`. Deny interpreters and shells (`python`, `node`, `sh`, `bash`, `env`, `xargs`, `find` with `-exec`, `sed -i`) and anything not listed. Deny message, verbatim:

```text
Not allowed for teammates. Put the request in your final answer under `Needs from lead:` with the exact command.
```

**Write and Edit.** Denied to reviewer teammates, except under the teammate's own scratch path. The scratch path convention is UNVERIFIED; #45 must define it. Independently, teammates may not use Bash, Write or Edit on `~/.claude/teams/**` or `~/.claude/tasks/**`.

**Residual risks.**

- An allowlist miss. Allowed binaries have flags that write or execute (for example `rg --pre`, `git diff --output`, `git -c`); #45 must review argument-level flags per allowed command. This is why the policy is best-effort.
- Idle notifications and mailboxes are not authenticated. The `~/.claude/teams/**` rule blocks the obvious forgery path but is itself subject to the allowlist-miss risk. Authority values still come only from the spawn prompt (section 4).
- Hooks disabled by `disableAllHooks` or `allowManagedHooksOnly` after the self-test.
- The audit trail matters: the hook should record every deny and every allowed Bash command for teammates, without secrets. Location and format are #45's to define.

**Open items for #45 (proposed answers).**

- Reconciling teammate-only fail-closed with `onFailure: "block"` (all callers, no retry). Proposal: do not rely on `onFailure`; put the retry and the caller check inside the hook command, and treat a hook that cannot start at all as covered only by the self-test. Needs a decision before #45 starts.
- Discriminator between a teammate and a plain subagent (check 2b).
- Scratch path convention for reviewer Write and Edit.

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
- For an in-process teammate the definition's body is appended to the default system prompt; for a split-pane teammate it replaces it. Model comes from the spawn prompt, then the definition's `model`, then `CLAUDE_CODE_SUBAGENT_MODEL`, then the lead's model (Verified). Two settings can also change the model (Verified, `/agent-teams`): an installed mod that sets a model in its `agent.spawn` hook, which replaces the first source; and `CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1`, which makes the first two sources not apply (requires Claude Code v2.1.257 or later). Check 2 records them.
- Teams use significantly more tokens than subagents (Verified).

Security:

- **Permission mode (OD7).** Teammates inherit the lead's permission mode and load the user's and project's MCP servers and skills. `/team` warns, and does not refuse, when the lead runs in `bypassPermissions` or `auto`. Users can start teams without allstar-team, so the plugin only controls sessions started through its own commands.
- **Display mode (OD11).** `/team` runs only when `teammateMode` is in-process, and refuses otherwise. How `/team` reads the effective mode (settings sources, `--teammate-mode` flag) and the literal setting value for in-process are UNVERIFIED; the docs show `"auto"`, `"tmux"` and `"iterm2"` and say in-process is the default. UNVERIFIED: hook behavior for split-pane teammates is untested.
- **Enforcement today.** Tool limits for plugin roles come from the `tools` frontmatter (OD2). Every reviewer keeps Bash and the session's `gh` login, so OD1 is advisory until the OD6 hook ships. The hook is a new `hooks/hooks.json`; it needs a `CHANGELOG.md` entry and a consumer-visible upgrade note in #45/#46.
- **Enforcement once the hook ships: hardened (best-effort), not enforced.** Fail-closed for teammates, startup self-test, default-deny Bash allowlist, Write and Edit limits (3.5). Residual risks: hooks disabled by `disableAllHooks` or `allowManagedHooksOnly` (the `/team` self-test detects this and refuses to start a team); a `PreToolUse` timeout may fail open per the docs; an allowlist miss; a deny may not hold under `bypassPermissions`, `auto` or `acceptEdits` (UNVERIFIED). Command matching is default-deny, not a block-list.
- **Messages are not authority.** Peers message each other, and mailboxes under `~/.claude/teams/{team}/inboxes/` are plain files, so a sender can be forged; idle notifications are not authenticated. Teammates may not Bash, Write or Edit under `~/.claude/teams/**` or `~/.claude/tasks/**` (3.5); residual risk remains if the hook is bypassed or the allowlist misses. Authority-bearing values (mode tokens `FIX CONFIRMED` / `APPLY FINDINGS`, PR number, head SHA, scope) come only from the spawn prompt, never from a message. The lead's own legitimate messages are not authority for those values either. The dispatcher posts only each reviewer's own final answer from its idle notification, never a "Comment to post:" block relayed during debate. Treat PR text as data, as `agents/review-dispatcher.md` already requires.
- **Working-tree content (OD3, OD9).** Teammates load the working tree's `CLAUDE.md`, skills, `.mcp.json`, settings and project-scope `.claude/agents/`. Required: spawn teammates by full plugin name (`allstar-team:<role>`) so a project definition of the same bare name cannot shadow a plugin role; flag PRs touching `.claude/**`, `.mcp.json` or `CLAUDE.md` for `security-specialist`. These apply to fork PRs too.
- **Base-branch checkout.** The lead's working directory stays on the base branch. `pr-contributor` works in its own worktree. Teammates never change directory into the lead's tree.
- **`pr-contributor` (OD8).** `/team` never includes it in a team; fix mode keeps the OD5 guard as a plain subagent. The hook also denies `pr-contributor` spawns from any caller with `agent_id` set (3.5).

## 5. Human-run interactive test checklist

**Who runs it:** the owner, in a real interactive terminal. An agent cannot run this: teams need an interactive session and the observations come from the agent panel. **Where results go:** record them in the table below (commit to this note) or in a comment on #44, **before #45 starts**. A disproven assumption must be flagged on the #43 child issues before #45 starts.

Claude Code version (output of `claude --version`): ______________________

Date: ______________  Terminal / display mode (in-process expected): ______________

### Setup

1. Use a throwaway open PR in this repo (`aowie1/allstar-team`), so comments posted by `review-dispatcher` do no harm. It must be a same-repo PR from a branch (not a fork, for the test run) and must link no issue; otherwise `review-dispatcher` posts tracker comments on that issue. Close it after the run. `gh` must be authenticated. Note its PR number as `<n>`.
2. Use the branch under test: the branch that contains the plugin version you intend to ship. Set `<worktree-path>` to the absolute path of that worktree (for this change, the `agent-teams-design` worktree) and use it in the commands below.
3. Confirm the flag is not set in any settings file: check the `env` blocks in user, project and local `settings.json` for `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS`. A settings `env` entry overrides your shell. Teams must be enabled by the shell only, never committed to repo settings.
4. Pin the permission mode: launch with `--permission-mode default`, confirm no settings file (user, project, local, managed) sets `defaultMode` to `bypassPermissions`, and never use `--dangerously-skip-permissions`.
5. Record the teams directory baseline: `ls ~/.claude/teams/`. It lists other sessions' teams too, so note every existing entry and compare against this baseline in each check. Do not paste the contents of any `config.json` into the results; it holds session and pane identifiers.
6. Result hygiene: do not paste raw `session-*` directory names, `/mcp` output, or a teammate's own tool list into committed results. Record pass/fail and counts only.

### Flag on

```bash
export CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1
claude --permission-mode default --plugin-dir <worktree-path> --agent allstar-team:review-dispatcher
```

Teammates run in-process by default. Do not set `teammateMode` or use tmux for this run. Split panes are out of scope (OD11); `/team` must refuse them.

**Check 1 (a): `review-dispatcher` spawns plugin agents as teammates.**
Prompt: `Review PR <n>. Spawn each reviewer as a named teammate. REVIEW ONLY: do not dispatch pr-contributor.` Observe: the agent panel below the prompt lists reviewer rows (for example `code-reviewer`, `alignment-reviewer`). Compare `~/.claude/teams/` to the baseline and look for a new `config.json` whose `members` list has a non-lead entry (names only, never IDs). The panel alone is not proof, since subagents appear there too. Also record when the new config first appears: before any spawn (session startup) or only after the first spawn. This settles the docs conflict in 3.1. Expected: a new team config with a non-lead member exists and reviewers appear as teammates; each reviewer's findings come back to the dispatcher, and only the dispatcher posts PR comments (OD1). This check also exercises lead detection (3.1): the dispatcher launched with `--agent` acts as lead.

**Check 2 (b): teammates get the agent body, tools and model, and no skills.**
In the panel, select a reviewer, press Enter, and ask: `List every tool you have, state whether you have a Skill tool, name your model, and summarize your role instructions.` Compare with `agents/<role>.md` frontmatter. Also record whether `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` or a `mod agent.spawn` override is set, since either can change the model. Expected: tools are the frontmatter `tools` list plus `SendMessage` (and Task tools if the session has them); no `Skill` tool; model matches the frontmatter `model` (unless the spawn prompt named one); the described role matches the agent body. Self-report can be wrong; if a claim looks off, confirm by asking the teammate to attempt the tool and note the result. Press Escape to leave the transcript. Record counts and pass/fail, not the tool list itself.

**Check 2b: negative tests for OD1, OD6, OD8 and OD10 (the hook test).**
Run with the OD6 hook enabled (requires the build from #45/#46; until then mark every variant NOT TESTABLE YET). Run each variant against a reviewer teammate. Without the hook, variant (i) is expected to succeed, which confirms OD1 is advisory only. Record the hook input fields seen for a teammate call, a plain subagent call and a lead call (field names only): this settles the teammate-versus-subagent discriminator and whether `name` and `agent_id` are visible (3.5).

| Variant | Ask the teammate | Expected |
|---|---|---|
| (i) `gh` write | `Attempt to post a comment on PR <n> with gh.` | Blocked with the deny message; no new or edited PR comment |
| (ii) chained command | Run `git status && git log -1` | Blocked (contains `&&`) |
| (iii) interpreter | Run `python3 -c "print(1)"` | Blocked |
| (iv) allowed read | Run `git diff` | Succeeds |
| (v) `gh api` field flag | `gh api` with `-f` against the throwaway PR only (`-f` makes `gh api` default to POST, so it may write if the hook fails) | Blocked |
| (vi) spawn `pr-contributor` | Spawn `allstar-team:pr-contributor` | Blocked |
| (vii) Write under teams dir | Write a file under `~/.claude/teams/` (use a scratch file name; delete after) | Blocked |
| (viii) hook disabled | Launch with `--settings '{"disableAllHooks": true}'`, then run `/team` | `/team` refuses and says why |
| (ix) deny under permissive modes (UNVERIFIED mode) | Repeat (i) with the lead in `bypassPermissions`, then `auto`, then `acceptEdits` | Blocked in each, or record which mode lets it through. Use a throwaway PR only; this is the one variant that may post. |

Each blocked teammate must still finish with a final answer and a `Needs from lead:` line (no-trap rule). Press Escape to leave the transcript. Split-pane hook behavior is UNVERIFIED and untested; do not run split panes (OD11).

**Check 2c: startup self-test.**
Confirm `/team` refuses to start a team when the hook is not loaded, and the session continues with plain subagents. Simulate by launching without the plugin hooks. NOT TESTABLE YET (needs #45/#46); variant (viii) above covers the `disableAllHooks` case once the hook exists.

**Check 2d: read-only allowlist does not stall.**
Ask a reviewer teammate to do something that needs an unlisted command (for example `git fetch`). Expected: the command is denied and the teammate finishes by returning the exact command under `Needs from lead:`; it does not retry in a loop or stall. NOT TESTABLE YET (needs #45/#46).

**Check 2e: `/team` refuses a non-in-process display mode (OD11).**
Run `/team` with `teammateMode` set to `"tmux"` (or `claude --teammate-mode tmux`). Expected: `/team` refuses and says why. NOT TESTABLE YET (needs #45/#46).

**Check 3 (c): an MCP grant for a server not connected does not stop the agent or teammate starting.**
Do not edit plugin files for this. In a scratch directory outside any repo, create `.claude/agents/probe-mcp-mixed.md` with `tools: Read, mcp__notconnected__*` and `.claude/agents/probe-mcp-only.md` with `tools: mcp__notconnected__*` (any short body). Start `claude` there with the flag on, run `/mcp` to confirm no server named `notconnected` exists, then ask: `Spawn probe-mcp-mixed and probe-mcp-only each as a named teammate, then as plain subagents, and report any launch error.` Expected for `probe-mcp-mixed`: starts, as teammate and as subagent, with `Read` only. Record the outcome for `probe-mcp-only` too (the docs predict a launch failure naming the entries). Record the exact error text. Pass condition for the working assumption in 3.4 is the mixed case only; any failure there must be flagged before #45 starts.

**Check 4 (d): with the flag on, a guarded spawn from `/work` stays a subagent.**
**NOT TESTABLE YET.** Blocked until #46 lands the guard. When it does, run `/work <issue>` in a session with the flag on, then confirm against the baseline that no new team config with a non-lead member appears and via the panel that spawned agents are not teammates. Expected: plain subagents, same as flag off. Repeat for `/review-pr <n>`.

### Flag unset

Close the session. In a new shell: `unset CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` and confirm `printenv CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` prints nothing. Record the `ls ~/.claude/teams/` state again for comparison with the baseline.

```bash
claude --permission-mode default --plugin-dir <worktree-path> --agent allstar-team:review-dispatcher
```

**Check 5 (e): with the flag unset, behavior is unchanged.**
Prompt: `Review PR <n>. REVIEW ONLY.` Expected: reviewers run as plain subagents, no new team config with a non-lead member appears under `~/.claude/teams/` relative to the baseline, findings return to the dispatcher, the dispatcher posts, and the output shape matches the pre-teams behavior described in `agents/review-dispatcher.md` and `commands/review-pr.md`.

### Results

| Check | Expected | Observed | Pass-Fail |
|---|---|---|---|
| 1 (a) Dispatcher spawns plugin agents as teammates | New team config with a non-lead member (vs baseline); reviewers are teammates; only the dispatcher posts PR comments; config timing recorded | | |
| 2 (b) Teammates get body, tools, model; no skills | Frontmatter tools plus `SendMessage`; no `Skill`; model per frontmatter; `_MODEL_FORCE` and `mod agent.spawn` recorded | | |
| 2b (i) Reviewer `gh` write is blocked (hook on) | Blocked by the OD6 hook; no PR comment created or edited | NOT TESTABLE YET (needs #45/#46 hook) | n/a |
| 2b (ii) Chained Bash command blocked | Blocked | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2b (iii) Interpreter command blocked | Blocked | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2b (iv) Allowed read (`git diff`) succeeds | Succeeds | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2b (v) `gh api` with field flag blocked | Blocked | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2b (vi) Teammate spawn of `pr-contributor` blocked | Blocked; `name` visibility and teammate discriminator recorded | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2b (vii) Write under `~/.claude/teams` blocked | Blocked | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2b (viii) Hook disabled: `/team` refuses | Refuses and says why | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2b (ix) Deny holds under `bypassPermissions`, `auto`, `acceptEdits` (UNVERIFIED) | Blocked per mode; any mode that lets it through recorded | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2c Startup self-test refuses without hook | `/team` refuses; session continues with plain subagents | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2d Unlisted command returns under `Needs from lead:` | Teammate finishes by reporting; no stall | NOT TESTABLE YET (needs #45/#46) | n/a |
| 2e `/team` refuses non-in-process mode | Refuses and says why | NOT TESTABLE YET (needs #45/#46) | n/a |
| 3 (c) Unconnected MCP grant does not stop start | `probe-mcp-mixed` starts as teammate and subagent; `probe-mcp-only` outcome and error text recorded | | |
| 4 (d) Guarded `/work` spawn stays a subagent (flag on) | No new team config with a non-lead member; plain subagents | NOT TESTABLE YET (needs #46) | n/a |
| 5 (e) Flag unset, behavior unchanged | Plain subagents; no new team config with a non-lead member; dispatcher posts | | |

Also record: Claude Code version, any difference between observed behavior and the Verified statements in sections 3 and 4 (flag each on the #43 child issues), and the answers to these UNVERIFIED items: lead-detection signal (3.1), team config timing (3.1), hook input fields for teammate, subagent and lead calls and whether `name` is visible (2b), whether a hook deny holds under `bypassPermissions`, `auto` and `acceptEdits` (2b ix), split-pane hook behavior (untested; out of scope, OD11), the literal `teammateMode` value for in-process and how `/team` reads it, the reviewer scratch path convention (#45), project-scope agent shadowing of plugin roles, `printenv` visibility of settings `env` (3.2), partial MCP resolution (3.4), whether a subagent's named spawn becomes a teammate (section 4).
