# allstar-team

A Claude Code plugin: agents in `agents/`, commands in `commands/`, the shared output spec in `docs/output-formats.md`, and small scripts in `scripts/`. See `README.md`.

This repo keeps `.claude/allstar-team.yml` local (gitignored), so agents reviewing this repo use the defaults.

## Work in a linked worktree, never the primary checkout

All new work happens in a linked git worktree. The primary checkout (the directory the repo was cloned into) is left alone, because it often has someone else's branch and uncommitted state.

Create a worktree from the primary checkout and work there:

```
git fetch origin
git worktree add -b <branch> ../worktrees/<name> origin/main
```

Worktrees branch from `origin/main` after `git fetch`, so the primary checkout's branch rarely needs updating. To update it, use a plain shell (a terminal outside Claude Code) or `ALLSTAR_ALLOW_PRIMARY=1` (below).

The project hook `.claude/hooks/require-worktree.py`, wired in `.claude/settings.json`, enforces this for Edit, Write, NotebookEdit and Bash:

- Edit, Write and NotebookEdit are denied when the target file (or, for a new file, its nearest existing parent directory, with symlinks resolved) is in a primary checkout. They are allowed in linked worktrees, including `--detach` ones, and outside any git repo. The hook expands `~` (and `~/...`) in the path but not `$VAR` or `~user`, so it checks the literal path the tool writes. (In Claude Code as tested, Read and Edit also expand `~/...` and do not expand `~user`; Write and NotebookEdit were not checked, and if they treat `~` differently, the hook checks a different path than the one written.)
- Bash git commands that target a primary checkout are allowed only from this allowlist:
  - read-only: `status`, `log`, `diff`, `show`, `rev-parse`, `ls-files`, `grep`, `blame`, `merge-base`, `rev-list`, `describe`, `ls-remote`, `ls-tree`, `cat-file`, `for-each-ref`, `show-ref`, `shortlog`, `name-rev`, `check-ignore`, `version`, `help`, `git --version`/`--help`, list-form `branch` (including `--contains`/`--merged <commit>`), `remote` and `remote -v`, `config --get`, query-form `symbolic-ref` (no `-d`, no second argument), `stash list`, and `tag` with no arguments or with `-l`/`--list`
  - `fetch`
  - `worktree add|remove|prune|list`

  Every other git subcommand is denied, and so is any global option other than `-C` and the pager/lock flags (so `-c`, `--git-dir`, `--work-tree` are denied), as well as an inline `GIT_DIR=`/`GIT_WORK_TREE=` prefix. The target is the session directory, adjusted for `cd`/`pushd <dir>` and `git -C <dir>`, plus any `--git-dir`/`--work-tree`.
- `gh pr checkout`, `gh pr merge -d|--delete-branch` (also a short cluster with no `=` that contains `d`, such as `-sd`; and `--delete-branch=<value>` or a short cluster whose last letter before the `=` is `d`, such as `-d=1` or `-sd=true`, unless the value is `false`, `0` or `f`, in any case) and `gh repo sync` are denied in a primary checkout.
- The hook skips heredoc bodies, splits the command on `;`, `&&`, `||`, `|`, `&`, parentheses and newlines, looks through `VAR=value`, `time`, `command`, `exec` and `nice` prefixes and the shell reserved words `!`, `{`, `if`, `then`, `elif`, `else`, `do`, `while` and `until`, and carries `export GIT_DIR=`/`GIT_WORK_TREE=` forward to later commands. `cd`/`pushd` options such as `--` are skipped.
- If the command cannot be parsed (for example unbalanced quotes in a comment or in `$'...'`), it is denied when the command mentions `git` or `gh` (including by path, such as `/usr/bin/git`) and any candidate target is a primary checkout. The candidates are the session directory and every `cd`/`pushd`, `-C`, `--git-dir` and `--work-tree` value in the text, a relative one resolved against the session directory and every earlier candidate. When that gives more than 64 candidates, more than it checks, the command is denied. The deny message explains how to simplify the command: split it, simplify its quoting, or use a plain heredoc delimiter such as `EOF`. Otherwise it is allowed.
- The same check also applies when a `<<` is followed by a delimiter the hook does not accept (anything but a plain, `'`- or `"`-quoted word of letters, digits, `_`, `.` and `-`, ended by a space, tab, newline, `;&|()<>` or the end of the command; so `<<\EOF`, `<<EOF$v` and a CRLF line ending after the delimiter are not accepted). That heredoc body is not skipped, so the command is also checked as usual. A heredoc ends only at a line equal to its delimiter (after leading tabs, for `<<-`), as in bash; a line that matches only once surrounding whitespace is trimmed does not end it (the body continues, as in bash), but it triggers this check.
- A primary checkout is a repo whose `git rev-parse --git-dir` equals its `--git-common-dir`, checked with every `GIT_*` variable removed from the environment.

The hook needs `python3` and git 2.31 or later (`rev-parse --path-format=absolute`). It fails open: if it hits any internal error (malformed hook input, git missing, or git older than 2.31, detected when `rev-parse` does not return absolute paths), it prints one line, `require-worktree: disabled (<reason>)`, to stderr and allows the call. That includes `git rev-parse` failing with anything other than a single `fatal:` line starting `fatal: not a git repository`, such as a broken `~/.gitconfig` or `.git/config`, unsafe ownership or a corrupt `.git`; the reason then shows git's `fatal:` line, or its first message line if there is none. In a Bash command the other targets are still checked, so a deny still wins and the line is printed only when nothing is denied. An unparseable Bash command is not an internal error; it is handled as described above. Failing open is right only for an accident guard like this one. A policy hook (such as the plugin merge-policy hook, #10) must fail closed, so do not copy this pattern into one.

### Escape hatch: `ALLSTAR_ALLOW_PRIMARY=1`

Setting `ALLSTAR_ALLOW_PRIMARY=1` when you start the session (`ALLSTAR_ALLOW_PRIMARY=1 claude`) disables the primary-checkout block for that whole session. It is an escape hatch only, for maintainers doing repo-level chores in the primary checkout. Do not set it by default. Agents must not set or suggest `ALLSTAR_ALLOW_PRIMARY`; stop and ask the user.

The hook reads the variable from its own process environment. Only the exact value `1` counts. Writing it inline in a command (`ALLSTAR_ALLOW_PRIMARY=1 git commit ...`) has no effect, and the command is still denied. An `env` entry for it in any Claude Code settings file also turns the hatch on, persistently, for every session that loads that file; do not use one for this.

### Known gaps

The hook prevents accidents. It is not a security boundary. It inspects only Edit, Write, NotebookEdit and the git and `gh` invocations it can parse. These are not blocked:

- non-git writes from Bash, such as `sed -i`, `>` redirects, `cp`, `rm` or scripts, and git's own file outputs such as `git diff --output=<file>`
- git or gh run through another program or a nested shell: `bash -c`, `sh -c`, `eval`, `xargs`, `env`, `sudo`, `find -exec`, aliases and shell functions
- command substitution and process substitution: backticks, `$(...)`, `<(...)`
- `popd`, `cd -` (the directory is left unchanged), and a `cd` inside a `( ... )` subshell, which is treated as if it carried on after the subshell
- an unparseable command, or one with a heredoc the hook is unsure of whose body is not skipped, that reaches the primary checkout only through a `GIT_DIR=`/`GIT_WORK_TREE=` prefix or `export` (the fallback above does not look for them)
- `gh` commands other than the three listed above (merge policy belongs to the plugin merge-policy hook, #10)
- a primary checkout reached through `GIT_DIR`/`GIT_WORK_TREE` set in the environment the session was started with (an inline prefix on the command, or an earlier `export GIT_DIR=`/`GIT_WORK_TREE=` in the same command, *is* caught)
- a shell variable assigned in the same command and used as a `cd`/`pushd` or `git -C` target (`R=<dir>; cd "$R"`): it is not resolved, so the session directory is checked instead. The hook expands variables only from its own environment, and only in Bash targets (`cd`/`pushd`, `git -C`, `--git-dir`/`--work-tree`, `GIT_DIR=`/`GIT_WORK_TREE=`)
- git run after `coproc`, inside `function f { ...; }`, or through `timeout` or `exec -a NAME`
- a glob as a `cd`/`pushd` target (`cd /path/prim*`): it is not expanded
- `fetch` with a `:` refspec or `--update-head-ok`, which can update local branches of the primary checkout
- `worktree add -B` or `-f`, or a worktree target inside the primary checkout
- `gh pr merge` with a short cluster that has a value and a letter after the `d` (`-ds=1`)
- a heredoc skip that runs past where bash ends the heredoc, hiding the lines after it: `${x:-<<EOF }` (with a space before `}`; not a heredoc in bash), a terminator inside command substitution (`$(cat <<EOF ... EOF)`), and a body line ending in `\`, which bash joins to the next line

### Over-denied (safe)

These are denied although they would not touch the primary checkout's work. Each fails safe:

- any write in a bare repo or a submodule: their git dir equals their common dir, so they count as primary checkouts
- `git init <dir>` run from the primary checkout. Use `git -C <parent> init <name>` instead
- a git or gh command, even a read-only one, when any fallback candidate (see above) is the primary checkout and the command has a `<<` whose delimiter the hook does not accept, including an unquoted `$[1<<2]` or `${x:-<<y}` (no space before `}`) and a heredoc whose delimiter line ends in CRLF, or a body line that triggers the check as described above
- a very long unparseable or unsure-heredoc command with git or gh and many relative `cd`/`pushd`/`-C` targets (more than 64 fallback candidates), wherever it runs

## Checks

There is no CI. Before pushing, run:

- `bash scripts/check-output-contract.sh` after editing a shared output block
- `bash scripts/test-require-worktree.sh` after changing the worktree hook
