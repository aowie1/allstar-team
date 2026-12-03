# Agent playbook: allstar-team

## Tracker

- **System:** GitHub Issues (`aowie1/allstar-team`)
- **Source of truth for status:** issue labels where they exist, otherwise the agent's tracker comment on the issue
- **How agents reach it:** `gh`
- **Key format:** #123

## States

Default lifecycle: `new → triaged → reviewed → ready → in-progress → in-review → done`, plus `blocked` and `needs-owner`.

| State | Marker | Enter when | Set by |
|---|---|---|---|
| in-progress | label `status:in-progress` plus a claim comment | an agent or human claims the issue | `engineering-pm` |
| all other states | tracker comment (marker comment on the issue) | the state changes | `engineering-pm`, `review-dispatcher` |
| done | issue closed | the linked PR is merged | GitHub (`Closes #N`) |

- The repo has no labels for the other states. Do not create them; record those states in the tracker comment.
- Never close an issue by hand; merging the PR does it.
- Moving an issue out of `needs-owner` needs a human.

## Ticket types

### Feature work

- **File when:** work is agreed and not yet tracked.
- **Labels:** `enhancement`; `documentation` for docs-only work; `accessibility` when the change is about accessibility.
- **Placement:** no milestone or project unless the user names one. Unassigned until claimed.
- **Parent:** none by default. If a child of a split issue, reference the parent as `Part of #N`.
- **Links:** the PR body contains `Closes #N`; the issue carries the tracker comment linking the PR.
- **Title / body:** imperative title; body has Problem, Approach, Out of scope, Acceptance criteria.

### Review follow-up

Non-blocking findings from PR review that are worth doing later.

- **File when:** a review finding is Medium or above and is not fixed in the PR.
- **Threshold:** Low findings are not filed. They stay in the PR comment. Judge by the finding's real severity, not by what `min_priority` displays.
- **Labels:** the work-type label (`bug` for a defect, otherwise `enhancement`), plus `review-follow-up` if that label exists in the repo. If it does not exist, do not create it; prefix the title with `[review follow-up]` instead and report `Playbook gap: label review-follow-up missing`.
- **Placement:** no milestone, no project, unassigned. Never apply `status:in-progress` to a follow-up.
- **Parent:** none.
- **Links:** body names the source PR and the finding id (`F2`) with `path:line`; comment on the PR listing the tickets filed.
- **Duplicates:** search open issues first; if one covers the finding, comment on it instead of filing.

### Bug

- **File when:** a defect is confirmed against the code.
- **Labels:** `bug`.
- **Placement:** unassigned until claimed.
- **Title / body:** what happens, what should happen, repro, affected files.

## Owner decisions (in addition to the defaults)

- A change to the output contract or the shared agent blocks that alters existing verdict, severity or result vocabulary.
- Anything that changes what an agent is allowed to do on its own (merge, approve, close, create labels).

## PR and branch policy

- **Branches:** `{agent}/{short-desc}`
- **Commits:** conventional commits (`feat:`, `fix:`, `docs:`)
- **PR body:** `Closes #N`, summary, test plan with gate evidence
- **PR opened by:** `engineering-pm` after dual review passes (code-reviewer and alignment-reviewer both APPROVE at the pushed head). It opens the PR, but never merges, approves or closes it.

## Never

- Never create labels, milestones or projects; report a `Playbook gap` instead.
- Never merge, approve or close a PR or issue.
- Never put secrets or personal data in a ticket, comment or PR.
