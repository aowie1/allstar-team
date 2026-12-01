#!/usr/bin/env bash
# Regression check: trusted-findings.sh must run on bash 3.2 (macOS /bin/bash) as well as bash 5.
#
#   check-trusted-findings-bash.sh [bash-binary...]
#
# Static guards run once, on any bash, over trusted-findings.sh and check-fix-scope.sh: no regex repeat count above 255 (bash 3.2 cannot compile it,
# so the test is false for every input) and no bash-4-only expansion (${x,,} ${x^^} declare -A
# mapfile readarray). Then --check-ids and --check-reason run under each given bash; with none
# given, /bin/bash, /opt/homebrew/bin/bash and bash on PATH, whichever exist. Run in CI on a macOS
# runner (bash 3.2) so a change to the id pattern or the lowercase expansion fails there.
# Needs jq. Exit status: 0 all pass; 1 any failure.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/trusted-findings.sh"
fail=0
bad() { echo "FAIL $*"; fail=1; }

# The script refuses to run from inside the repo it lives in (by design), so run it from here.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

# --- static guards ---------------------------------------------------------------------------
for f in "$script" "$root/scripts/check-fix-scope.sh"; do
  big="$(grep -oE '\{[0-9]+(,[0-9]*)?\}' "$f" | tr -d '{}' | tr ',' '\n' | awk '$1 > 255' | head -1)"
  [ -z "$big" ] || bad "${f##*/}: regex repeat count $big exceeds 255 (bash 3.2 cannot compile it)"
  if grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(,,|\^\^)|declare -A|local -A|mapfile|readarray' "$f"; then
    bad "bash-4-only construct in ${f##*/} (listed above)"
  fi
done

# --- behaviour under each bash ---------------------------------------------------------------
if [ $# -gt 0 ]; then
  shells=("$@")
else
  shells=()
  for b in /bin/bash /opt/homebrew/bin/bash "$(command -v bash || true)"; do
    [ -x "$b" ] || continue
    case " ${shells[*]-} " in *" $b "*) ;; *) shells+=("$b") ;; esac
  done
fi

run() { # run <bash> <mode> <stdin>: print the JSON line; the exit status is checked by expect
  printf '%s' "$3" | "$1" "$script" "$2" 2>&1 || true
}

expect() { # expect <label> <output> <jq-filter-that-must-be-true>
  if ! jq -e "$3" >/dev/null 2>&1 <<<"$2"; then bad "$sh: $1: got: $2"; fi
}

long="$(printf 'a:F1,%.0s' $(seq 1 250))x:F1" # well over 1000 characters, all in the allowed set

for sh in "${shells[@]}"; do
  echo "bash: $sh ($("$sh" -c 'echo $BASH_VERSION'))"
  ok="code-reviewer:F1,qa-specialist:F12,system-design-architect:F6"
  expect "valid id list" "$(run "$sh" --check-ids "$ok")" \
    '.ok == true and (.ids | length) == 3 and (.ids | index("qa-specialist:F12") != null)'
  expect "bare id 3" "$(run "$sh" --check-ids "3")" '.ok == false and (.refusal | startswith("bare finding id rejected"))'
  expect "bare id F3" "$(run "$sh" --check-ids "F3")" '.ok == false and (.refusal | startswith("bare finding id rejected"))'
  expect "semicolon" "$(run "$sh" --check-ids "code-reviewer:F1;qa-specialist:F2")" \
    '.ok == false and (.refusal | startswith("ids may contain only"))'
  expect "newline inside list" "$(run "$sh" --check-ids $'code-reviewer:F1,\nqa-specialist:F2')" \
    '.ok == false and (.refusal | startswith("ids may contain only"))'
  expect "over 1000 chars" "$(run "$sh" --check-ids "$long")" '.ok == false and (.refusal | startswith("id list too long"))'
  expect "plain reason" "$(run "$sh" --check-reason "Not in scope for this PR")" '.ok == true'
  expect "mixed-case reserved token" "$(run "$sh" --check-reason "Review Only please")" \
    '.ok == false and .refusal == "reason contains a reserved token"'
  expect "reserved colon form" "$(run "$sh" --check-reason "ROUND: 3")" \
    '.ok == false and .refusal == "reason contains a reserved token"'
  expect "bad reason char" "$(run "$sh" --check-reason "a <b>")" '.ok == false and (.refusal | startswith("reason must be"))'
done

[ "$fail" -eq 0 ] && echo "ok: trusted-findings.sh bash compatibility"
exit "$fail"
