#!/usr/bin/env python3
"""PreToolUse hook: keep new work out of the primary checkout.

Denies Edit/Write/NotebookEdit, mutating git commands, and `gh pr checkout`,
`gh pr merge -d|--delete-branch` and `gh repo sync` whose target is a primary
checkout (a repo whose git dir equals its common dir), so new work happens in a
linked worktree. Targets outside any git repo, and linked worktrees, are
allowed. ESCAPE_HATCH below turns the hook off for a whole session.

This guards against accidents. It is not a security boundary: non-git writes
from Bash (sed -i, redirects, scripts) are not inspected. See CLAUDE.md for the
known gaps.

Reads the hook input JSON on stdin. To deny, prints a PreToolUse
permissionDecision of "deny" and exits 0. Otherwise prints nothing and exits 0,
so the normal permission flow applies. On any internal error it fails open:
one stderr line, exit 0. That includes git rev-parse failing for a reason other
than "not a git repository" (broken git config, unsafe ownership, corrupt .git);
in a Bash command, only when no other target is denied.
Do not copy this fail-open pattern into a policy hook (such as the plugin
merge-policy hook, #10): policy hooks must fail closed.
Needs git >= 2.31 (rev-parse --path-format).

If the heredoc scanner (strip_heredocs) causes trouble, the fallback is to
remove heredoc stripping and accept false denies in the primary checkout, not to
add more parsing.
"""
import json
import os
import re
import shlex
import subprocess
import sys

# ESCAPE HATCH: ALLSTAR_ALLOW_PRIMARY=1
# When this variable is set to 1 in the environment Claude Code was started
# with (for example `ALLSTAR_ALLOW_PRIMARY=1 claude`), this hook allows
# everything and the primary-checkout block is disabled for that whole session.
# It is an escape hatch only, for maintainers doing repo-level chores in the
# primary checkout. It is read from this hook process's own environment, never
# from the Bash command text, so an inline `ALLSTAR_ALLOW_PRIMARY=1 git commit`
# is still denied.
ESCAPE_HATCH = "ALLSTAR_ALLOW_PRIMARY"

SUGGESTION = "git worktree add -b <branch> ../worktrees/<name> origin/main"

# git subcommands allowed in the primary checkout without further checks.
READ_ONLY = {"status", "log", "diff", "show", "rev-parse", "ls-files", "grep", "blame", "fetch",
             "merge-base", "rev-list", "describe", "ls-remote", "ls-tree", "cat-file",
             "for-each-ref", "show-ref", "shortlog", "name-rev", "check-ignore", "version", "help"}
WORKTREE_OK = {"list", "add", "remove", "prune"}
# Global git options that do not change the target or behaviour.
HARMLESS_GLOBAL = {"--no-pager", "-P", "--paginate", "-p", "--no-optional-locks"}
# `git branch` flags that only list, and the ones among them that take an optional commit.
BRANCH_LIST_FLAGS = {"-a", "--all", "-r", "--remotes", "-v", "-vv", "--verbose", "-l", "--list",
                     "--show-current", "--color", "--no-color", "--column", "--no-column",
                     "-i", "--ignore-case", "--omit-empty"}
BRANCH_COMMIT_FLAGS = {"--contains", "--no-contains", "--merged", "--no-merged", "--points-at"}
TAG_WRITE_FLAGS = {"-d", "--delete", "-a", "--annotate", "-s", "--sign", "-u", "-f", "--force",
                   "-m", "-F", "-e", "--edit"}
SYMREF_READ_FLAGS = {"-q", "--quiet", "--short", "--recurse", "--no-recurse"}
# Prefixes that run the next word as the command.
WRAPPERS = {"time", "command", "exec", "nice"}
# Shell reserved words that can stand in front of a command (`if git ...`, `do git ...`, `{ git ...`).
KEYWORDS = {"!", "{", "if", "then", "elif", "else", "do", "while", "until"}
ASSIGNMENT = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)", re.S)
PUNCT = set("();<>|&\n")
# The delimiter after `<<`: `EOF`, `-EOF`, ` 'EOF'`, `"EOF"`.
HEREDOC_WORD = re.compile(r"(-?)[ \t]*(['\"]?)([A-Za-z0-9_.-]+)\2(?=[ \t\n;&|()<>]|$)")
# Redirect operators. Any other token mixing `<`/`>` with `;&|()` also separates commands (`&&>`, `;>`).
REDIRECT_OPS = {"<", ">", ">>", "<<", "<<<", "<>", ">|", "&>", "&>>", ">&", "<&"}
# git or gh, also by path (`/usr/bin/git`), for the unparseable-command fallback.
GIT_OR_GH = re.compile(r"(^|[\s;&|(`/])(git|gh)(\s|$)")
# `cd`/`pushd <dir>`, `-C <dir>` and `--git-dir`/`--work-tree[=]<dir>` for the fallback.
FALLBACK_TARGET = re.compile(r"(?:(?:^|[\s;&|(])(?:cd|pushd)[ \t]+(?:-[-LPe@]*[ \t]+)*|[ \t]-C[ \t]+"
                             r"|[ \t]--(?:git-dir|work-tree)[= \t])(\"[^\"\n]*\"|'[^'\n]*'|[^\s;&|()]+)")
# Most candidates the fallback checks (each costs one git call). Beyond it, it denies.
FALLBACK_MAX = 64
SHORT_CLUSTER = re.compile(r"-[A-Za-z]+")
# `--delete-branch=<v>` or a short cluster ending in `d=<v>` (`-d=1`, `-sd=true`).
DELETE_BRANCH_VALUE = re.compile(r"(?:--delete-branch|-[A-Za-z]*d)=(.*)", re.S)


def git_dirs(path):
    """Return (git_dir, common_dir) for the repo containing path, or None if not in a repo.

    Raises RuntimeError if git rev-parse fails for any reason other than "not a git
    repository" (broken config, unsafe ownership, corrupt .git), or if git is older than 2.31.
    """
    path = os.path.realpath(path)
    while not os.path.exists(path):
        parent = os.path.dirname(path)
        if parent == path:
            return None
        path = parent
    if not os.path.isdir(path):
        path = os.path.dirname(path)
    # Drop every GIT_* variable so the session's environment cannot redirect detection.
    # LC_ALL=C keeps git's messages in English for the stderr match below.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env["LC_ALL"] = "C"
    r = subprocess.run(
        ["git", "-C", path, "rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir"],
        capture_output=True, encoding="utf-8", errors="surrogateescape", env=env,
    )
    if r.returncode != 0:
        lines = [s.strip() for s in r.stderr.splitlines() if s.strip()]
        fatal = [s for s in lines if s.startswith("fatal:")]
        # Only git's own single fatal: line counts. A config value or path that git echoes
        # can add a second "fatal: not a git repository" line of its own.
        if len(fatal) == 1 and re.match(r"fatal: not a git repository\b", fatal[0]):
            return None
        # Broken config, unsafe ownership, corrupt .git: fail open loudly, not silently.
        # Show git's fatal: line (a warning may come first), else the first non-empty line.
        first = (fatal[0] if fatal else lines[0] if lines else "")[:200]
        raise RuntimeError(f"git rev-parse failed in {path}: {first}")
    lines = r.stdout.split("\n")
    if len(lines) < 2:
        return None
    if not (os.path.isabs(lines[0]) and os.path.isabs(lines[1])):
        # git < 2.31 echoes the unknown --path-format option and exits 0.
        raise RuntimeError("git >= 2.31 is required for rev-parse --path-format")
    return os.path.realpath(lines[0]), os.path.realpath(lines[1])


def primary_root(path):
    """Return the primary checkout's root if path is inside a primary checkout, else None."""
    dirs = git_dirs(path)
    if dirs is None or dirs[0] != dirs[1]:
        return None
    common = dirs[1]
    return os.path.dirname(common) if os.path.basename(common) == ".git" else common


def resolve(base, d):
    """A Bash target (cd/pushd, git -C, --git-dir/--work-tree, GIT_DIR=/GIT_WORK_TREE=)."""
    return os.path.normpath(os.path.join(base, os.path.expanduser(os.path.expandvars(d))))


def resolve_file(base, p):
    """An Edit/Write/NotebookEdit path. Only `~` and `~/...` are expanded (not `$VAR` or
    `~user`): the tool writes the literal path."""
    if p == "~" or p.startswith("~/"):
        p = os.path.expanduser(p)
    return os.path.normpath(os.path.join(base, p))


def parse_git(args, cwd):
    """Split argv after `git` into (targets, unsafe_global, sub, rest).

    targets: directories the command acts on (cwd after every -C, plus any
    --git-dir/--work-tree). unsafe_global: a global option other than -C and the
    pager/lock flags was given (-c, --git-dir, --work-tree, ...).
    """
    targets, extra, unsafe = [], [], False
    i = 0
    while i < len(args) and args[i].startswith("-"):
        a = args[i]
        if a in ("-C", "-c", "--git-dir", "--work-tree"):
            val = args[i + 1] if i + 1 < len(args) else ""
            if a == "-C":
                cwd = resolve(cwd, val)
            else:
                unsafe = True
                if a != "-c":
                    extra.append(val)
            i += 2
            continue
        if a.startswith(("--git-dir=", "--work-tree=")):
            extra.append(a.split("=", 1)[1])
        if a not in HARMLESS_GLOBAL:
            unsafe = True
        i += 1
    targets = [cwd] + [resolve(cwd, d) for d in extra if d]
    sub = args[i] if i < len(args) else None
    return targets, unsafe, sub, args[i + 1:]


def git_allowed(args, unsafe, sub, rest):
    """True if the git command is on the primary-checkout allowlist."""
    if sub is None:
        return not unsafe or args in (["--version"], ["--help"])
    if unsafe:
        return False
    if sub in READ_ONLY:
        return True
    if sub == "worktree":
        return bool(rest) and rest[0] in WORKTREE_OK
    if sub == "branch":
        positional, i = [], 0
        while i < len(rest):
            a = rest[i]
            if a in BRANCH_COMMIT_FLAGS:
                if i + 1 < len(rest) and not rest[i + 1].startswith("-"):
                    i += 1  # the commit after the flag is not a new branch name
            elif a.startswith("-"):
                name = a.split("=", 1)[0]
                if a not in BRANCH_LIST_FLAGS and name not in BRANCH_COMMIT_FLAGS | {"--format", "--sort"}:
                    return False
            else:
                positional.append(a)
            i += 1
        return not positional or "-l" in rest or "--list" in rest
    if sub == "remote":
        return rest in ([], ["-v"], ["--verbose"])
    if sub == "config":
        return bool(rest) and rest[0] == "--get"
    if sub == "symbolic-ref":
        flags = [a for a in rest if a.startswith("-")]
        return all(f in SYMREF_READ_FLAGS for f in flags) and len(rest) - len(flags) <= 1
    if sub == "stash":
        return rest[:1] == ["list"]
    if sub == "tag":
        listing = not rest or "-l" in rest or "--list" in rest
        return listing and not TAG_WRITE_FLAGS.intersection(rest)
    return False


def gh_denied(args):
    """args: argv after `gh`. True for gh commands that change the local checkout."""
    i = 0
    while i < len(args) and args[i].startswith("-"):
        i += 2 if args[i] in ("-R", "--repo") else 1
    words, rest = args[i:i + 2], args[i + 2:]
    if words == ["pr", "checkout"] or words == ["repo", "sync"]:
        return True
    return words == ["pr", "merge"] and any(deletes_branch(a) for a in rest)


def deletes_branch(a):
    """True for a `gh pr merge` argument that deletes the branch."""
    m = DELETE_BRANCH_VALUE.fullmatch(a)
    if m:
        return m.group(1).lower() not in ("false", "0", "f")
    return a in ("-d", "--delete-branch") or bool(SHORT_CLUSTER.fullmatch(a) and "d" in a)


def strip_heredocs(command, unsure):
    """Drop heredoc bodies, which are data, not commands, and may hold unbalanced quotes.

    Only an unquoted `<<` in command text starts a heredoc. A `<<` inside quotes, a
    comment, or `$(( ))`/`(( ))` arithmetic does not, so a later line is never
    hidden by mistake. It aims to strip nothing it cannot match, and to record what it
    is unsure of, but it is not a full shell parser. A `<<` whose delimiter it does not
    accept is left in place and recorded in unsure, so check_bash also applies the fallback. A
    body line is a terminator only when it equals the delimiter exactly (after leading
    tabs, for `<<-`); a line that matches only once trimmed is recorded in unsure too.
    """
    out, pending = [], []
    # Open contexts: '"' double quotes, ')' $( ), '`' backticks, 'p' ( ), 'a' arithmetic.
    stack = []
    i, n = 0, len(command)
    while i < n:
        c, top = command[i], (stack[-1] if stack else None)
        if c == "\n" and pending and top not in ('"', "a"):
            out.append(c)
            i += 1
            while pending and i < n:  # skip body lines up to each delimiter line
                j = command.find("\n", i)
                j = n if j < 0 else j
                line, (dash, word) = command[i:j], pending[0]
                if (line.lstrip("\t") if dash else line) == word:
                    pending.pop(0)
                elif line.strip() == word:
                    unsure.append(i)  # not a terminator for bash: keep skipping, as bash does
                i = j + 1
            continue
        step = 1
        if c == "\\":
            step = 2
        elif c == "$" and command.startswith("$((", i):
            stack.append("a")
            step = 3
        elif c == "$" and command.startswith("$(", i):
            stack.append(")")
            step = 2
        elif c == "`":
            if top == "`":
                stack.pop()
            else:
                stack.append("`")
        elif top == '"':
            if c == '"':
                stack.pop()
        elif top == "a":
            if c == "(":
                stack.append("p")
            elif c == ")":
                stack.pop()
                if command.startswith(")", i + 1):
                    step = 2
        elif c == "'" or (c == "$" and command.startswith("$'", i)):
            # single quotes: no escapes; $'...': backslash escapes
            j = i + (2 if c == "$" else 1)
            while j < n and command[j] != "'":
                j += 2 if c == "$" and command[j] == "\\" else 1
            step = j + 1 - i
        elif c == '"':
            stack.append('"')
        elif c == "(":
            stack.append("a" if command.startswith("((", i) else "p")
            step = 2 if stack[-1] == "a" else 1
        elif c == ")":
            if top in (")", "p"):
                stack.pop()
        elif c == "#" and (i == 0 or command[i - 1] in " \t\n;&|()"):
            j = command.find("\n", i)
            step = (n if j < 0 else j) - i  # a comment, up to the newline
        elif command.startswith("<<<", i):
            step = 3  # here-string
        elif command.startswith("<<", i):
            m = HEREDOC_WORD.match(command, i + 2)
            if m:
                pending.append((m.group(1), m.group(3)))
                step = m.end() - i
            else:
                unsure.append(i)
                step = 2
        out.append(command[i:i + step])
        i += step
    return "".join(out)


def segments(command, unsure):
    """Yield the argv of each simple command, split on ; & | ( ) and newlines.

    Redirections and their targets are dropped. Quoted newlines stay in one token.
    Raises ValueError if the command cannot be tokenized. unsure: see strip_heredocs.
    """
    lex = shlex.shlex(strip_heredocs(command, unsure), posix=True, punctuation_chars="();<>|&\n")
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = ""
    seg, skip = [], False
    for tok in lex:
        if skip:
            skip = False
        elif set(tok) <= PUNCT:
            redirect = "<" in tok or ">" in tok
            if not redirect or tok not in REDIRECT_OPS:
                if seg:
                    yield seg
                seg = []
            elif seg and seg[-1].isdigit():
                seg.pop()  # fd number, as in 2>/dev/null
            skip = redirect  # the redirect target (a file, or an fd after >&)
        else:
            seg.append(tok)
    if seg:
        yield seg


def check_bash(command, cwd):
    """Return (root, command) for the first denied command, or None.

    command is None when the whole command could not be parsed, or held a heredoc
    the scanner is unsure of; root is also None when that command had too many
    directory targets to check. A target whose rev-parse fails does not stop
    the other targets being checked: any deny wins, and only if nothing is denied is
    the first such error raised (fail open).
    """
    errors, unsure = [], []
    try:
        segs = list(segments(command, unsure))
    except ValueError:
        segs = None
    if (segs is None or unsure) and GIT_OR_GH.search(command):
        # Unparseable (odd quoting), or a heredoc the hook is unsure of (its body may hold a
        # `cd` that never runs): deny git/gh if any candidate is a primary checkout. The
        # candidates are cwd and every cd/pushd, -C, --git-dir and --work-tree value, each
        # resolved against every earlier candidate (more candidates can only over-deny).
        # More than FALLBACK_MAX candidates is denied at once: never dropped, never slow.
        dirs, seen = [cwd], {cwd}
        for m in FALLBACK_TARGET.finditer(command):
            d = m.group(1)
            if d[0] in "'\"":
                d = d[1:-1]
            if d == "-":
                continue
            for r in [resolve(b, d) for b in dirs]:
                if r not in seen:
                    if len(dirs) >= FALLBACK_MAX:
                        return None, None  # too many to check; main() words the reason
                    seen.add(r)
                    dirs.append(r)
        for d in dirs:
            root = checked_root(d, errors)
            if root:
                return root, None  # main() words the reason for this case
    if segs is None:  # unparseable: allow the rest
        if errors:
            raise errors[0]
        return None
    exported = []  # GIT_DIR/GIT_WORK_TREE values from `export`, seen by later segments
    for argv in segs:
        extra = list(exported)
        while argv:
            m = ASSIGNMENT.fullmatch(argv[0])
            if m:
                # inline VAR=value prefixes, including ALLSTAR_ALLOW_PRIMARY (ignored)
                if m.group(1) in ("GIT_DIR", "GIT_WORK_TREE") and m.group(2):
                    extra.append(m.group(2))
                argv = argv[1:]
            elif argv[0] in KEYWORDS:
                argv = argv[1:]
            elif os.path.basename(argv[0]) in WRAPPERS:
                nice = os.path.basename(argv[0]) == "nice"
                argv = argv[1:]
                while argv and argv[0].startswith("-"):
                    argv = argv[2:] if nice and argv[0] == "-n" else argv[1:]
            else:
                break
        if not argv:
            continue
        prog = os.path.basename(argv[0])
        if prog in ("cd", "pushd"):
            args = argv[1:]
            while args and args[0].startswith("-") and args[0] != "-":
                args = args[1:]  # -L, -P, --
            if not args:
                cwd = resolve(cwd, "~")
            elif args[0] != "-":  # `cd -` (previous dir) is unknown here: keep cwd
                cwd = resolve(cwd, args[0])
        elif prog == "export":
            for a in argv[1:]:
                m = ASSIGNMENT.fullmatch(a)
                if m and m.group(1) in ("GIT_DIR", "GIT_WORK_TREE") and m.group(2):
                    exported.append(m.group(2))
        elif prog == "git":
            targets, unsafe, sub, rest = parse_git(argv[1:], cwd)
            targets += [resolve(cwd, d) for d in extra]
            unsafe = unsafe or bool(extra)
            for target in targets:
                root = checked_root(target, errors)
                if root and not git_allowed(argv[1:], unsafe, sub, rest):
                    return root, " ".join(argv)
        elif prog == "gh" and gh_denied(argv[1:]):
            root = checked_root(cwd, errors)
            if root:
                return root, " ".join(argv)
    if errors:
        raise errors[0]
    return None


def checked_root(path, errors):
    """primary_root(path), but an error (a broken repo, or a path git or the OS cannot take,
    such as one with a NUL byte) is recorded in errors and None returned."""
    try:
        return primary_root(path)
    except (RuntimeError, ValueError, OSError) as e:
        errors.append(e)
        return None


def deny(reason):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": reason,
    }}))
    sys.exit(0)


def main():
    if os.environ.get(ESCAPE_HATCH) == "1":
        return  # escape hatch, see the comment at the top of this file
    data = json.load(sys.stdin)
    tool = data.get("tool_name")
    tool_input = data.get("tool_input") or {}
    cwd = data.get("cwd") or os.getcwd()
    if tool in ("Edit", "Write", "NotebookEdit"):
        path = tool_input.get("notebook_path") or tool_input.get("file_path")
        if not path:
            return
        path = resolve_file(cwd, path)
        root = primary_root(path)
        if root:
            deny(f"require-worktree: {path} is in the primary checkout {root}. "
                 f"Do new work in a linked worktree instead. From {root} run: {SUGGESTION} "
                 f"and edit the file there.")
    elif tool == "Bash":
        hit = check_bash(tool_input.get("command") or "", cwd)
        if hit:
            root, cmd = hit
            where = f"in the primary checkout {root}" if root else "that may target a primary checkout"
            what = (f"denied a git/gh command {where} "
                    f"(command could not be fully parsed"
                    f"{'' if root else ', and has too many directory targets to check'}; "
                    f"split it, simplify its quoting, "
                    f"or use a plain heredoc delimiter such as EOF)" if cmd is None
                    else f"`{cmd}` targets the primary checkout {root}, and this command is not "
                         f"on the primary-checkout allowlist (see CLAUDE.md)")
            deny(f"require-worktree: {what}. "
                 f"Do new work in a linked worktree instead. From {root or 'the primary checkout'} "
                 f"run: {SUGGESTION} "
                 f"and run the command there.")


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as e:  # fail open: never block work because the guard itself broke
        # Do not copy this into a policy hook (such as the plugin merge-policy hook, #10):
        # policy hooks must fail closed.
        # One line, with control and non-ASCII characters escaped.
        reason = f"{type(e).__name__}: {e}".encode("unicode_escape").decode("ascii")
        print(f"require-worktree: disabled ({reason})", file=sys.stderr)
        sys.exit(0)
