#!/usr/bin/env bash
# Feed PreToolUse hook-input fixtures to .claude/hooks/require-worktree.py and check each decision.
set -euo pipefail

# Isolate from the caller: no GIT_* variables (GIT_DIR, GIT_WORK_TREE, ...) may redirect the
# fixture git to another repo.
for v in $(compgen -e | grep '^GIT_' || true); do unset "$v"; done

root="$(cd "$(dirname "$0")/.." && pwd)"
hook="$root/.claude/hooks/require-worktree.py"
# The real interpreter, resolved before HOME is faked below (pyenv/asdf shims need the real HOME).
py="$(python3 -c 'import sys; print(sys.executable)')"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/require-worktree.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

# Isolate from the caller's global and system git config. The hook drops GIT_* from its own
# git's environment, so only HOME/XDG_CONFIG_HOME isolate it: GIT_CONFIG_NOSYSTEM reaches only
# the fixture git, and system git config is not isolated for the hook's own git.
# (GIT_CONFIG_GLOBAL needs git 2.32.)
mkdir -p "$tmp/home/.config" "$tmp/pybin"
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" GIT_CONFIG_NOSYSTEM=1
# `python3` for the settings.json command, pointing at the interpreter resolved above.
ln -s "$py" "$tmp/pybin/python3"

g() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@" >/dev/null 2>&1; }

primary="$tmp/primary"
mkdir -p "$primary/sub"
g init -q -b main "$primary"
echo x > "$primary/sub/file.txt"
g -C "$primary" add .
g -C "$primary" commit -q -m init
g -C "$primary" worktree add -b feature "$tmp/linked"
g -C "$primary" worktree add --detach "$tmp/detached"
g init -q -b main "$tmp/other"
mkdir -p "$tmp/norepo" "$tmp/nobin" "$tmp/oldgit" "$tmp/warngit"
# A git < 2.31 stand-in: rev-parse echoes the unknown --path-format option and exits 0.
printf '#!/bin/sh\nprintf "%%s\\n" --path-format=absolute .git .git\n' > "$tmp/oldgit/git"
chmod +x "$tmp/oldgit/git"
# A git that prints a warning before its fatal: line and fails.
printf '#!/bin/sh\nprintf "warning: w\\nfatal: real\\n" >&2\nexit 128\n' > "$tmp/warngit/git"
chmod +x "$tmp/warngit/git"
ln -s "$primary" "$tmp/link"
# A primary checkout whose .git/config cannot be parsed.
g init -q -b main "$tmp/badconfig"
printf '[core\n' > "$tmp/badconfig/.git/config"
# A primary checkout whose config error message contains "not a git repository".
g init -q -b main "$tmp/notrepomsg"
printf '[core]\n\trepositoryformatversion = not a git repository\n' >> "$tmp/notrepomsg/.git/config"
# The same, with an encoded newline: git's message gets a second line starting
# "fatal: not a git repository".
g init -q -b main "$tmp/notrepomsgnl"
printf '[core]\n\trepositoryformatversion = "x\\nfatal: not a git repository"\n' >> "$tmp/notrepomsgnl/.git/config"
# A primary checkout whose config includes a broken file with a non-UTF-8 name, so git's
# stderr is not valid UTF-8. Skipped below when the filesystem rejects the name.
g init -q -b main "$tmp/badutf8"
badinc="$tmp/inc$(printf '\377')"
badutf8=""
if { printf '[core\n' > "$badinc"; } 2>/dev/null; then
  printf '[include]\n\tpath = %s\n' "$badinc" >> "$tmp/badutf8/.git/config"
  badutf8="$tmp/badutf8"
fi
# A json.py that shadows the stdlib one when PYTHONPATH is honoured.
mkdir -p "$tmp/evilpy"
printf 'import sys\nsys.exit(3)\n' > "$tmp/evilpy/json.py"
P="$primary" L="$tmp/linked" N="$tmp/norepo"

fails=0
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

# run <stdin> [env...]: sets out, err, rc. Runs the hook directly, or, when $wired is set,
# that settings.json command string through sh -c as Claude Code would.
wired=""
run() {
  local input="$1"; shift
  rc=0
  if [ -n "$wired" ]; then
    out="$(printf '%s' "$input" | env -u ALLSTAR_ALLOW_PRIMARY CLAUDE_PROJECT_DIR="$root" \
      PATH="$tmp/pybin:$PATH" "$@" sh -c "$wired" 2>"$tmp/err")" || rc=$?
  else
    out="$(printf '%s' "$input" | env -u ALLSTAR_ALLOW_PRIMARY "$@" "$py" "$hook" 2>"$tmp/err")" || rc=$?
  fi
  err="$(cat "$tmp/err")"
}

# hook_input <tool> <cwd> <file_path-or-command>: prints the hook-input JSON
hook_input() {
  "$py" -c 'import json,sys; t,c,a=sys.argv[1:]; k={"Bash":"command","NotebookEdit":"notebook_path"}.get(t,"file_path"); print(json.dumps({"hook_event_name":"PreToolUse","tool_name":t,"cwd":c,"tool_input":{k:a}}))' "$@"
}

# check <label> <allow|deny> <tool> <cwd> <file_path-or-command> [env...]
check() {
  local label="$1" want="$2" tool="$3" cwd="$4" arg="$5"; shift 5
  check_input "$label" "$want" "$(hook_input "$tool" "$cwd" "$arg")" "$@"
}

# check_input <label> <allow|deny> <stdin> [env...]: as check, with the hook input given as is
check_input() {
  local label="$1" want="$2" input="$3"; shift 3
  run "$input" "$@"
  if [ "$rc" -ne 0 ] || [ -n "$err" ]; then fail "$label: exit $rc, stderr: $err"; return; fi
  if [ "$want" = allow ]; then
    if [ -z "$out" ]; then echo "ok   $label (allow)"; else fail "$label: want allow, got: $out"; fi
  elif printf '%s' "$out" | grep -q '"permissionDecision": "deny"'; then
    if printf '%s' "$out" | grep -qF 'git worktree add -b <branch> ../worktrees/<name> origin/main'; then
      echo "ok   $label (deny)"
    else
      fail "$label: deny message lacks the worktree command"
    fi
  else
    fail "$label: want deny, got: ${out:-<empty>}"
  fi
}

# fail_open <label> <stdin> [env...]: no decision, exit 0, one "disabled" line on stderr
fail_open() {
  local label="$1" input="$2"; shift 2
  run "$input" "$@"
  if [ "$rc" -eq 0 ] && [ -z "$out" ] && [ "$(printf '%s\n' "$err" | grep -c '^require-worktree: disabled (')" = 1 ] \
     && [ "$(printf '%s\n' "$err" | wc -l)" -eq 1 ]; then
    echo "ok   $label (fail open)"
  else
    fail "$label: rc=$rc out=$out err=$err"
  fi
}

# Edit / Write / NotebookEdit
check "primary Edit"                  deny  Edit  "$P" "$P/sub/file.txt"
check "primary Write"                 deny  Write "$P" "$P/new.txt"
check "primary subdirectory Edit"     deny  Edit  "$P/sub" "file.txt"
check "primary path not existing yet" deny  Write "$tmp" "$P/a/b/c/new.txt"
check "primary via symlink"           deny  Edit  "$tmp" "$tmp/link/sub/file.txt"
check "primary NotebookEdit"          deny  NotebookEdit "$P" "$P/nb.ipynb"
check "linked worktree Edit"          allow Edit  "$P" "$L/sub/file.txt"
check "linked worktree Write"         allow Write "$P" "$L/new.txt"
check "linked NotebookEdit"           allow NotebookEdit "$P" "$L/nb.ipynb"
check "detached worktree Edit"        allow Edit  "$P" "$tmp/detached/sub/file.txt"
check "detached worktree Write"       allow Write "$P" "$tmp/detached/new.txt"
check "TMPDIR path outside a repo"    allow Write "$tmp" "$N/x.txt"
check "linked path not existing yet"  allow Write "$P" "$L/a/b/new.txt"
check "GIT_DIR in env is ignored"     allow Edit  "$P" "$L/sub/file.txt" GIT_DIR="$P/.git"
check "GIT_COMMON_DIR in env ignored" deny  Edit  "$P" "$P/sub/file.txt" GIT_COMMON_DIR="$tmp/other/.git"
# File-tool paths are not variable-expanded: the tool writes the literal path.
check "Edit \$VAR path not expanded"   deny  Edit  "$P" '$RW_X/sub/file.txt' RW_X="$N"
check "Write \$VAR path not expanded"  deny  Write "$P" "$P/\$RW_SECRET/x.txt" RW_SECRET=rw-secret-value
if printf '%s' "$out" | grep -qF rw-secret-value; then
  fail "Write \$VAR path not expanded: output contains the variable's value"
fi
check "Edit ~user path not expanded"   deny  Edit  "$P" '~root/x'

# Bash: denied in the primary checkout
check "git -C primary commit"         deny  Bash "$N" "git -C $P commit -m x"
check "cd primary && git add"         deny  Bash "$N" "cd $P && git add ."
check "pushd primary && git add"      deny  Bash "$N" "pushd $P && git add ."
check "git -c x=y commit"             deny  Bash "$P" "git -c x=y commit -m x"
check "git -c x=y -C primary commit"  deny  Bash "$N" "git -c a.b=c -C $P commit -m x"
check "--git-dir= --work-tree= commit" deny Bash "$N" "git --git-dir=$P/.git --work-tree=$P commit -m x"
check "--git-dir <dir> commit"        deny  Bash "$N" "git --git-dir $P/.git commit -m x"
check "inline GIT_DIR= commit"        deny  Bash "$N" "GIT_DIR=$P/.git git commit -m x"
check "git commit in subdirectory"    deny  Bash "$P/sub" "git commit -m x"
check "git checkout in primary"       deny  Bash "$P" "git checkout -b other"
check "git branch create in primary"  deny  Bash "$P" "git branch other"
check "git symbolic-ref write"        deny  Bash "$P" "git symbolic-ref HEAD refs/heads/x"
check "git symbolic-ref -d"           deny  Bash "$P" "git symbolic-ref -d HEAD"
check "git stash push"                deny  Bash "$P" "git stash"
check "git tag create"                deny  Bash "$P" "git tag v1"
check "time git commit"               deny  Bash "$P" "time git commit -m x"
check "command git commit"            deny  Bash "$P" "command git commit -m x"
check "nice -n 5 git commit"          deny  Bash "$P" "nice -n 5 git commit -m x"
check "exec git commit"               deny  Bash "$P" "exec git commit -m x"
check "second command after ;"        deny  Bash "$P" "git status; git push"
check "status NL commit"              deny  Bash "$P" $'git status\ngit commit -m x'
check "echo NL commit"                deny  Bash "$P" $'echo hi\ngit commit -m x'
check "blank line then commit"        deny  Bash "$P" $'git status\n\ngit commit -m x'
check "cd primary NL git add"         deny  Bash "$N" $'cd '"$P"$'\ngit add .'
check "gh pr checkout in primary"     deny  Bash "$P" "gh pr checkout 12"
check "gh -R o/r pr checkout"         deny  Bash "$P" "gh -R o/r pr checkout 12"
check "gh pr merge --delete-branch"   deny  Bash "$P" "gh pr merge 12 --squash --delete-branch"
check "gh pr merge -d"                deny  Bash "$P" "gh pr merge 12 -d"
check "gh repo sync"                  deny  Bash "$P" "gh repo sync"
check "heredoc body with odd quote"   deny  Bash "$P" $'git commit -F - <<\'EOF\'\nDon\'t break it\nEOF'
check "comment with odd quote"        deny  Bash "$P" $'git status\ngit commit -m x  # don\'t'
check "ANSI-C quoted message"         deny  Bash "$P" $'git commit -m $\'it\\\'s\''
check "unparseable git log in primary" deny Bash "$P" "git log --grep \"it's"
check "redirect glued to separator"   deny  Bash "$P" "git status;>f git commit -m x"
check "cd -- primary && git add"      deny  Bash "$N" "cd -- $P && git add ."
check "gh pr merge -sd cluster"       deny  Bash "$P" "gh pr merge 1 -sd"
check "gh pr merge --delete-branch=true" deny Bash "$P" "gh pr merge 1 --delete-branch=true"
check "gh pr merge -d=true"            deny  Bash "$P" "gh pr merge 1 -d=true"
check "gh pr merge -sd=1"              deny  Bash "$P" "gh pr merge 1 -sd=1"
check "\\f heredoc delimiter NL commit" deny Bash "$P" $'cat <<EOF\fx\nbody\nEOF\fx\ngit commit -m x'
check "\\f heredoc with cd in body"     deny  Bash "$P" $'cat <<EOF\fx\ncd '"$N"$'\nEOF\fx\ngit commit -m x'
check "CRLF heredoc with cd in body"   deny  Bash "$P" $'cat <<EOF\r\ncd '"$N"$'\r\nEOF\r\ngit commit -m x'
check "<<\\EOF from norepo, git -C primary" deny Bash "$N" $'cat <<\\EOF\nx\nEOF\ngit -C '"$P"$' commit -m x'
check "<<EOF<CR>x delimiter NL commit" deny  Bash "$P" $'cat <<EOF\rx\nbody\nEOF\rx\ngit commit -m x'
# A heredoc ends only at a line equal to its delimiter (after leading tabs, for <<-).
check "terminator with trailing space" deny  Bash "$P" $'cat <<EOF\nEOF \n: <<Z\nEOF\ngit commit -m x'
check "tab-indented terminator, <<"    deny  Bash "$P" $'cat <<EOF\n\tEOF\n: <<Z\nEOF\ngit commit -m x'
check "space-indented terminator, <<-" deny  Bash "$P" $'cat <<-EOF\n  EOF\n: <<Z\nEOF\ngit commit -m x'
# Each half of the exact-terminator rule on its own. The GIT_DIR= prefix variant needs the
# body to keep being skipped (the fallback does not see GIT_DIR=); the git log variant needs
# the trimmed match to trigger the fallback.
check "trimmed terminator from norepo, git -C primary" deny Bash "$N" $'cat <<EOF\nEOF \n: <<Z\nEOF\ngit -C '"$P"$' commit -m x'
check "trimmed terminator from norepo, GIT_DIR=" deny Bash "$N" $'cat <<EOF\nEOF \n: <<Z\nEOF\nGIT_DIR='"$P"$'/.git git commit -m x'
check "trimmed terminator, then git log" deny Bash "$P" $'cat <<EOF\nEOF \nEOF\ngit log -1'
# Unsure heredocs whose body holds a `cd` that never runs: later relative targets are
# resolved from the session directory too, and -C counts as a target.
check "CRLF heredoc, body cd, cd ../primary" deny Bash "$N" $'cat <<EOF\r\ncd /tmp\nEOF\r\ncd ../primary && git commit -m x'
check "CRLF heredoc, body cd, -C ../primary" deny Bash "$N" $'cat <<EOF\r\ncd /tmp\nEOF\r\ngit -C ../primary commit -m x'
check "EO\\ F join, tab EOF, git -C primary" deny Bash "$N" $'cat <<EOF\nEO\\\nF\n\tEOF\ngit -C '"$P"$' commit -m x'
check "<<\\EOF, body cd, cd ../primary"     deny Bash "$N" $'cat <<\\EOF\ncd /tmp\nEOF\ncd ../primary && git commit -m x'
check "<<EOF<CR>x, body cd, -C ../primary" deny Bash "$N" $'cat <<EOF\rx\ncd /tmp\nEOF\rx\ngit -C ../primary commit -m x'
check "CRLF heredoc, git status from norepo" allow Bash "$N" $'cat <<EOF\r\nx\r\nEOF\r\ngit status'
# Too many fallback candidates to check is a deny, never a silently dropped candidate.
check "CRLF heredoc, 5 -C targets, cd ../primary" deny Bash "$N" \
  $'cat <<EOF\r\ncd /tmp\nEOF\r\ngit -C a1 status; git -C a2 status; git -C a3 status; git -C a4 status; git -C a5 status; cd ../primary && git commit -m x'
check "unparseable, 6 make -C, cd ../primary" deny Bash "$N" \
  "make -C d1; make -C d2; make -C d3; make -C d4; make -C d5; make -C d6; cd ../primary && git commit -m x # it's"
# ...and is cheap however long the command is.
big=$'cat <<\\EOF\nx\nEOF\n'
i=0
while [ "$i" -lt 5000 ]; do big="$big cd a$i;"; i=$((i + 1)); done
big="$big git status"
t0="$(date +%s)"
check "unsure heredoc, 5000 relative cds" deny Bash "$N" "$big"
t1="$(date +%s)"
if [ $((t1 - t0)) -gt 5 ]; then fail "unsure heredoc, 5000 relative cds: took $((t1 - t0)) s (limit 5)"; fi
check "export GIT_DIR then commit"    deny  Bash "$N" "export GIT_DIR=$P/.git; git commit -m x"
check "escape hatch inline ignored"   deny  Bash "$P" "ALLSTAR_ALLOW_PRIMARY=1 git commit -m x"
check "escape hatch other value"      deny  Bash "$P" "git commit -m x" ALLSTAR_ALLOW_PRIMARY=0
check "single-quoted <<EOF NL commit" deny  Bash "$P" $'echo \'<<EOF\'\ngit commit -m x'
check "double-quoted <<EOF NL commit" deny  Bash "$P" $'echo "<<EOF"\ngit commit -m x'
check "\$(( << )) NL commit"          deny  Bash "$P" $'echo $(( 1 << 2 ))\ngit commit -m x'
check "(( << )) NL commit"            deny  Bash "$P" $'(( x = 1 << 2 ))\ngit commit -m x'
check "commented <<EOF NL commit"     deny  Bash "$P" $'git status # <<EOF\ngit commit -m x'
check "<<'EOF'x delimiter NL commit"  deny  Bash "$P" $'cat <<\'EOF\'x\nbody\nEOFx\ngit commit -m x'
check "<<EO\"F\" delimiter NL commit"  deny  Bash "$P" $'cat <<EO"F"\nbody\nEOF\ngit commit -m x'
check "<<EOF\$v delimiter NL commit"   deny  Bash "$P" $'cat <<EOF$v\nbody\nEOF$v\ngit commit -m x'
check "\$[1<<2] NL commit"            deny  Bash "$P" $'echo $[1<<2]\ngit commit -m x'
check "\${x:-<<EOF} NL commit"        deny  Bash "$P" $'echo ${x:-<<EOF}\ngit commit -m x'
check "&&> glued to separator"        deny  Bash "$P" "git status &&>/dev/null git commit -m x"
check "||> glued to separator"        deny  Bash "$P" "git status ||>/dev/null git commit -m x"
check "unparseable /usr/bin/git"      deny  Bash "$P" "/usr/bin/git commit -m \"it's"
check "unparseable /usr/local/bin/git" deny Bash "$P" "/usr/local/bin/git commit -m \"it's"
check "unparseable after cd primary"  deny  Bash "$N" "cd $P && git commit -m \"it's"
check "unparseable after cd -- 'primary'" deny Bash "$N" "cd -- '$P' && git commit -m \"it's"
# Shell reserved words in front of git
check "if true; then git commit"      deny  Bash "$P" "if true; then git commit -m x; fi"
check "if git commit; then"           deny  Bash "$P" "if git commit -m x; then echo ok; fi"
check "for ...; do git add"           deny  Bash "$P" 'for f in a b; do git add $f; done'
check "{ git commit; } 2>&1"          deny  Bash "$P" "{ git commit -m x; } 2>&1"
check "! git commit"                  deny  Bash "$P" "! git commit -m x"
check "until git commit; do"          deny  Bash "$P" "until git commit -m x; do :; done"
check "f() { git commit; }; f"        deny  Bash "$P" "f() { git commit -m x; }; f"
check "while ...; do git commit"      deny  Bash "$P" "while true; do git commit -m x; done"
check "if ...; else git commit"       deny  Bash "$P" "if false; then :; else git commit -m x; fi"

# Bash: allowed in the primary checkout
check "git worktree add from primary" allow Bash "$P" "git worktree add -b x ../worktrees/x origin/main"
check "git status in primary"         allow Bash "$P" "git status"
check "git -C primary log"            allow Bash "$N" "git -C $P log --oneline"
check "read-only chain in primary"    allow Bash "$P" "git fetch origin && git diff && git branch -vv && git remote -v && git config --get user.name"
check "more read-only in primary"     allow Bash "$P" "git merge-base HEAD main; git rev-list -n1 HEAD; git describe --always; git ls-tree HEAD; git cat-file -t HEAD; git for-each-ref; git show-ref; git shortlog -s; git name-rev HEAD; git check-ignore x; git version; git help log"
check "git symbolic-ref query"        allow Bash "$P" "git symbolic-ref refs/remotes/origin/HEAD"
check "git symbolic-ref --short HEAD" allow Bash "$P" "git symbolic-ref --short HEAD"
check "git --version / bare remote"   allow Bash "$P" "git --version && git remote"
check "git branch --contains/--merged" allow Bash "$P" "git branch --contains HEAD && git branch --merged main"
check "stash list / tag -l"           allow Bash "$P" "git stash list && git tag -l 'v*' && git tag"
check "redirects in primary"          allow Bash "$P" "git branch 2>/dev/null; git status > $N/out 2>&1"
check "quoted NL in primary log"      allow Bash "$P" $'git log --grep "a\ncommit"'
check "gh pr merge without -d (merge policy is the plugin merge-policy hook, #10)" allow Bash "$P" "gh pr merge 12 --squash"
check "gh pr merge --delete-branch=false" allow Bash "$P" "gh pr merge 1 --delete-branch=false"
check "gh pr merge -d=false"          allow Bash "$P" "gh pr merge 1 -d=false"
check "here-string then git status"   allow Bash "$P" "cat <<<'x'; git status"
check "\$((1<<2)) then git status"    allow Bash "$P" 'echo $((1<<2)); git status'
check "<<- tab-indented EOF, git log" allow Bash "$P" $'cat <<-EOF\n\tbody\n\tEOF\ngit log -1'
check "<<'EOF' / <<\"EOF\", git log"   allow Bash "$P" $'cat <<\'EOF\'\nx\nEOF\ncat <<"EOF"\ny\nEOF\ngit log -1'
check "git -C norepo init x from primary" allow Bash "$P" "git -C $N init x"
check "heredoc body skipped in primary" allow Bash "$P" $'git status <<\'EOF\'\ndon\'t\nEOF\ngit log -1'
check "non-git command in primary"    allow Bash "$P" "ls -la"
check "heredoc body names git commit" allow Bash "$P" $'cat <<EOF\ngit commit -m x\nEOF\ngit status'
check "<<-'EOF' body names git commit" allow Bash "$P" $'cat > '"$N"$'/f <<-\'EOF\'\n\tgit commit -m "it\'s"\n\tEOF\ngit log -1'
check "&> redirect is not a separator" allow Bash "$P" "git status &>/dev/null"

# Bash: allowed in a linked worktree
check "git commit in linked"          allow Bash "$L" "git add . && git commit -m x"
check "quoted multi-line -m in linked" allow Bash "$L" $'git commit -m "line one\n\nline two"'
check "cd linked from primary"        allow Bash "$P" "cd $L && git commit -m x"
check "git -C linked commit"          allow Bash "$P" "git -C $L commit -m x"
check "gh pr checkout in linked"      allow Bash "$L" "gh pr checkout 12"
check "heredoc commit in linked"      allow Bash "$L" $'git commit -m "$(cat <<\'EOF\'\nfix: it\'s fine\n\nbody line\nEOF\n)"'
check "odd-quote git log in linked"   allow Bash "$L" "git log --grep \"it's"
check "here-string in linked"         allow Bash "$L" "git commit -F - <<<'msg'"
check "unparseable after cd linked"   allow Bash "$N" "cd $L && git commit -m \"it's"
check "if true; then git commit linked" allow Bash "$L" "if true; then git commit -m x; fi"
check "if git commit; then linked"    allow Bash "$L" "if git commit -m x; then echo ok; fi"
check "for ...; do git add linked"    allow Bash "$L" 'for f in a b; do git add $f; done'
check "{ git commit; } 2>&1 linked"   allow Bash "$L" "{ git commit -m x; } 2>&1"
check "! git commit linked"           allow Bash "$L" "! git commit -m x"
check "until git commit; do linked"   allow Bash "$L" "until git commit -m x; do :; done"
check "f() { git commit; }; f linked" allow Bash "$L" "f() { git commit -m x; }; f"
check "if ...; then git status primary" allow Bash "$P" "if true; then git status; fi"

# Escape hatch from the hook's own environment
check "escape hatch in env: Edit"     allow Edit "$P" "$P/sub/file.txt" ALLSTAR_ALLOW_PRIMARY=1
check "escape hatch in env: commit"   allow Bash "$P" "git commit -m x" ALLSTAR_ALLOW_PRIMARY=1

# Fail open
fail_open "malformed stdin" "not json"
fail_open "git missing" '{"tool_name":"Edit","cwd":"/","tool_input":{"file_path":"'"$P"'/sub/file.txt"}}' PATH="$tmp/nobin"
fail_open "git older than 2.31" '{"tool_name":"Edit","cwd":"/","tool_input":{"file_path":"'"$P"'/sub/file.txt"}}' PATH="$tmp/oldgit"
fail_open "invalid .git/config" '{"tool_name":"Edit","cwd":"/","tool_input":{"file_path":"'"$tmp"'/badconfig/x.txt"}}'
case "$err" in
  *"fatal: "*) echo "ok   invalid .git/config: reason shows git's fatal: line" ;;
  *) fail "invalid .git/config: reason lacks git's fatal: line: $err" ;;
esac
fail_open "config value says \"not a git repository\"" '{"tool_name":"Edit","cwd":"/","tool_input":{"file_path":"'"$tmp"'/notrepomsg/x.txt"}}'
fail_open "config value with newline + \"fatal: not a git repository\"" '{"tool_name":"Edit","cwd":"/","tool_input":{"file_path":"'"$tmp"'/notrepomsgnl/x.txt"}}'
fail_open "warning before fatal:" '{"tool_name":"Edit","cwd":"/","tool_input":{"file_path":"'"$P"'/sub/file.txt"}}' PATH="$tmp/warngit"
case "$err" in
  *"warning: w"*) fail "warning before fatal: reason shows the warning: $err" ;;
  *"fatal: real"*) echo "ok   warning before fatal: reason shows git's fatal: line" ;;
  *) fail "warning before fatal: reason lacks git's fatal: line: $err" ;;
esac
# A broken target must not stop the other targets being checked (any deny wins).
B="$tmp/badconfig"
check "broken -C target; commit in primary" deny Bash "$P" "git -C $B status; git commit -m x"
check "cd broken; git -C primary commit"     deny Bash "$N" "cd $B && git status && git -C $P commit -m x"
check "unparseable: broken cwd, cd primary"  deny Bash "$B" "cd $P && git commit -m \"it's"
fail_open "only broken targets in a chain" "$(hook_input Bash "$N" "git -C $B status; cd $B && git log -1")"
# A target the OS rejects (a NUL byte, written in the Python source) is recorded like a broken one.
check_input "NUL-byte -C target; commit in primary" deny "$("$py" -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":"git -C /x\0y status; git commit -m x"}}))' "$P")"
if [ -n "$badutf8" ]; then
  check "non-UTF-8 git stderr; commit in primary" deny Bash "$P" "git -C $badutf8 status; git commit -m x"
  fail_open "only non-UTF-8 broken target" "$(hook_input Bash "$N" "git -C $badutf8 status")"
else
  echo "skip non-UTF-8 git stderr; commit in primary (filesystem rejects the file name)"
fi

# Wiring: .claude/settings.json must run the hook on PreToolUse for Edit, Write, NotebookEdit
# and Bash. Each matching command is run exactly as written, through sh -c.
settings="$root/.claude/settings.json"
wrc=0
"$py" -I -c '
import json, re, sys
tools = ("Edit", "Write", "NotebookEdit", "Bash")
def covers(m):
    if m in (None, "", "*"):
        return True
    try:
        return all(re.fullmatch(m, t) for t in tools)
    except (re.error, TypeError):
        return False
try:
    with open(sys.argv[1]) as f:
        s = json.load(f)
except (OSError, ValueError) as e:
    sys.stderr.write(f"{type(e).__name__}: {e}")
    sys.exit(2)
hooks = s.get("hooks") if isinstance(s, dict) else None
entries = (hooks.get("PreToolUse") if isinstance(hooks, dict) else None) or []
cmds = [h["command"] for e in entries if isinstance(e, dict) and covers(e.get("matcher"))
        for h in e.get("hooks") or []
        if isinstance(h, dict) and h.get("type") == "command" and h.get("command")]
if not cmds:
    sys.exit(1)
sys.stdout.write("".join(c + "\0" for c in cmds))
' "$settings" > "$tmp/wired" 2>"$tmp/wired.err" || wrc=$?
if [ "$wrc" -eq 0 ]; then
  while IFS= read -r -d '' wired; do
    check "settings.json hook: primary Edit"  deny  Edit "$N" "$P/sub/file.txt"
    check "settings.json hook: linked Edit"   allow Edit "$N" "$L/sub/file.txt"
    check "settings.json hook: primary Bash commit" deny Bash "$P" "git commit -m x"
    check "settings.json hook: hostile PYTHONPATH Edit" deny Edit "$N" "$P/sub/file.txt" PYTHONPATH="$tmp/evilpy"
  done < "$tmp/wired"
  wired=""
elif [ "$wrc" -eq 1 ]; then
  fail "settings.json: no PreToolUse hook command whose matcher covers Edit, Write, NotebookEdit and Bash"
else
  fail "settings.json: cannot read or parse $settings (exit $wrc): $(cat "$tmp/wired.err")"
fi

if [ "$fails" -ne 0 ]; then
  echo "$fails failure(s)"; exit 1
fi
echo "all passed"
