#!/usr/bin/env bash
# Fail if an agent's copy of a shared block differs from its canonical block in docs/.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

block() { # block <name> <file>: print lines between the markers, exclusive
  awk -v s="<!-- $1:start -->" -v e="<!-- $1:end -->" \
    '$0==s{on=1;next} $0==e{on=0} on' "$2"
}

fail=0
check() { # check <name> <spec> <file>...
  local name="$1" spec="$root/docs/$2"; shift 2
  local want; want="$(block "$name" "$spec")"
  [ -n "$want" ] || { echo "FAIL canonical $name block missing in $spec"; fail=1; return; }
  local f
  for f in "$@"; do
    if [ "$(block "$name" "$f")" != "$want" ]; then
      echo "FAIL $name differs or is missing: ${f#"$root"/}"
      fail=1
    fi
  done
}

check output-contract output-formats.md "$root"/agents/*.md
check review-template output-formats.md \
  "$root/agents/code-reviewer.md" \
  "$root/agents/alignment-reviewer.md" \
  "$root/agents/security-specialist.md" \
  "$root/agents/review-dispatcher.md" \
  "$root/agents/test-quality-reviewer.md"
check project-playbook project-playbook.md \
  "$root/agents/engineering-pm.md" \
  "$root/agents/review-dispatcher.md" \
  "$root/agents/principal-engineer.md" \
  "$root/agents/pr-contributor.md"
check held-grammar output-formats.md \
  "$root/agents/review-dispatcher.md"

[ "$fail" -eq 0 ] && echo "ok: shared blocks match docs/"
exit "$fail"
