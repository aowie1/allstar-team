<!--
Copy to .claude/allstar-team.md in your project and fill it in.
Delete every section that does not apply; a short playbook beats a complete one.
Rules: one per line, imperative, exact label/status/parent names in `code`.
Guide and worked example: docs/project-playbook.md in the allstar-team repo.
-->

# Agent playbook: {project name}

## Tracker

- **System:** {GitHub Issues | GitHub Project N | Jira | Linear | docs/ROADMAP.md}
- **Source of truth for status:** {labels | board column | ticket field}
- **How agents reach it:** {`gh` | Jira via Atlassian MCP (`engineering-pm` only; see docs/project-playbook.md) | `{cli}` | files}
- **Key format:** {#123 | PROJ-123}

## States

Delete this section if the default lifecycle (`new → triaged → reviewed → ready → in-progress → in-review → done`, plus `blocked`, `needs-owner`) fits.

| State | Marker | Enter when | Set by |
|---|---|---|---|
| {state} | {`label` or field value} | {event} | {agent or human} |

Transitions that need a human: {e.g. anything to `done`; moving out of `needs-owner`}.

## Ticket types

One block per type. Same fields in each, so nothing is inferred. Remove fields that do not apply.

### Feature work

- **File when:** {event}
- **Labels:** always {`label`, ...}; never {`label`: reason}; {`label`} only if {condition}
- **Placement:** {sprint | milestone | backlog}; assignee {rule}; priority {rule}
- **Parent:** {rule, or a table from area to parent key}
- **Links:** {e.g. ticket links to PR; PR body has `Closes {key}`}
- **Title / body:** {format and required sections}

### Review follow-up

Non-blocking findings from PR review that are worth doing later.

- **File when:** a review finding is {Medium | High} or above and is not fixed in the PR.
- **Threshold:** below that is not filed; it stays in the PR comment.
- **Labels:** always {`label`, `follow-up-label`}; never {`label`: reason}
- **Placement:** {backlog only; no sprint; unassigned}
- **Parent:**

  | Area | Parent |
  |---|---|
  | {area} | {key} |

- **Links:** {ticket to PR}

### Bug

- **File when:** {event}
- **Labels:**
- **Placement:**

## Owner decisions (in addition to the defaults)

The defaults already stop for: new dependency or service, multi-table schema change, auth model change, payments, de-scoping, security trade-offs.

- {project-specific, e.g. anything touching the billing provider}

## PR and branch policy

- **Branches:** `{agent}/{short-desc}`
- **Commits:** {conventional commits | other}
- **PR body:** {required sections, e.g. `Closes {key}`}
- **PR opened by:** {user only | `engineering-pm` after dual review}

## Never

- {hard rule, with the reason in a clause}

## Example ticket

{One real ticket, as it should look when an agent files it: title, labels, placement, parent, links.}
