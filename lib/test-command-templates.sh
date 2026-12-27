#!/usr/bin/env bash
# Tests for the bash fragments in commands/ideate.md and commands/stridify.md.
#
# OpenCode runs every bash call in a fresh process and expands each
# dollar-sign-plus-digit sequence in a command template into the user's
# arguments before the model reads it. So this suite:
#
#   1. Lints both command files: no dollar-digit sequence, no <plugin-root>,
#      the fresh-shell rule stated once, and in every fenced bash block the
#      helper resolver and the helper source precede every sti_ call, and
#      every variable read is assigned in the block or named on its
#      "# Carried forward:" line. Planted bad files prove each rule fires.
#      Every block, and every helper a block sources, must also work in zsh:
#      no name zsh treats specially is assigned, and no bash-only feature the
#      lint knows is used.
#   2. Expands each template the way OpenCode does and checks it is unchanged.
#   3. Runs every fragment in a brand-new shell with nounset on and only the
#      literal values it is handed, chaining the "carry:" lines it prints,
#      in a scratch git repo with the helpers installed project-locally.
#   4. Checks the text for OpenCode 1 and OpenCode 2: both versions' tool
#      names, how a background answer, a failed call and a stopped agent are
#      handled, and the warning about shell marks. Planted copies prove that
#      each rule fires.
#   5. Checks the resolver: project install before global, global alone, in
#      $XDG_CONFIG_HOME and in ~/.config, a
#      stride-opencode-ideation checkout, and a refusal (that sources nothing)
#      for a user's project that merely has its own lib/filename.sh.
#
# A PowerShell mirror of the lint lives at lib/test-command-templates.ps1. The
# zsh rules and the text rules of point 4 are only here.
#
# Run:
#   ./lib/test-command-templates.sh
#
# Runs the blocks in bash, then again in zsh (lib/both_shells.sh).
#
# Exits 0 if all tests pass, non-zero otherwise.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUNDLE="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [ ! -f "$BUNDLE/commands/ideate.md" ] || [ ! -f "$BUNDLE/commands/stridify.md" ]; then
  # Installed copies of lib/ have no commands/ beside them; this suite needs
  # a checkout.
  printf 'SKIP  commands/ not found beside lib/ (run this from a checkout)\n\n0 passed, 0 failed\n'
  exit 0
fi

PASS=0
FAIL=0
ROOT=""

cleanup() {
  if [ -n "$ROOT" ] && [ -d "$ROOT" ]; then
    rm -rf "$ROOT"
  fi
}
trap cleanup EXIT

ROOT="$(mktemp -d)"
# A space in every scratch path, so an unquoted expansion anywhere fails.
TMP="$ROOT/command templates"
mkdir -p "$TMP"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/both_shells.sh"

ok() { PASS=$(( PASS + 1 )); printf 'PASS  %s\n' "$1"; }
no() { FAIL=$(( FAIL + 1 )); printf 'FAIL  %s\n' "$1"; if [ -n "${2:-}" ]; then printf '      %s\n' "$2"; fi; }

# --- the lint ---------------------------------------------------------------

# Agent names the @-reference rule protects: this bundle's agents/*.md.
LINT_AGENTS="$(cd "$BUNDLE/agents" && ls *.md | sed 's/\.md$//' | paste -sd, -)"
# Map every sti_ function to the lib/*.sh file that defines it.
LINT_HELPERS="$(cd "$BUNDLE/lib" && grep -oE '^sti_[a-z_]+\(\)' *.sh | sed -E 's/^([^:]+):(sti_[a-z_]+)\(\)$/\2=\1/' | paste -sd, -)"
export LINT_AGENTS LINT_HELPERS
cat > "$TMP/lint.py" <<'PY'
"""Lint OpenCode command templates. Prints one line per violation."""
import os
import re
import sys

RESOLVER_FIRST = '# Find the helpers: the project install, then the global install, then a stride-opencode-ideation checkout.'
RULE = '**Every bash call is a fresh shell.**'
DOLLAR_DIGIT = re.compile(r'\$\{?[0-9]')
FENCE = re.compile(r'^(\s*)```bash\s*$')
VAR_READ = re.compile(r'\$\{?([A-Z_][A-Z0-9_]*)')
VAR_SET = re.compile(r'(?:^|[\s;(])([A-Z_][A-Z0-9_]*)=')
READ_VARS = re.compile(r'\bread\s+(?:-r\s+)?([A-Z_][A-Z0-9_ ]*)')
STI_CALL = re.compile(r'\b(sti_[a-z_]+)\b')
SOURCE = re.compile(r'^\s*\.\s+"\$STI_LIB/([a-z_]+\.sh)"')
ALWAYS_SET = {'HOME', 'XDG_CONFIG_HOME', 'ZSH_VERSION', 'STI_ROOT', 'STI_LIB'}
# OpenCode's @-reference pattern for command templates (1.16): an @ that does
# not follow a word character or a backtick. A match naming an agent becomes
# an agent call at expansion time, before any step runs. OpenCode 1 also attaches
# the file or folder it names; a <placeholder> names none.
FILE_REF = re.compile(r'(?<![\w`])@(\.?[^\s`,.]*(?:\.[^\s`,.]+)*)')
AGENTS = {a for a in os.environ.get('LINT_AGENTS', '').split(',') if a}


# Which lib/*.sh defines each sti_ function, from LINT_HELPERS
# ("name=file,..."), built from the helpers' own definitions.
HELPERS = dict(kv.split('=', 1) for kv in os.environ.get('LINT_HELPERS', '').split(',') if '=' in kv)


# Every name zsh calls special: `path` is tied to PATH, `status` is read-only,
# `argv` is the arguments, and so on. A test below compares this list with the
# installed zsh. IFS, OPTIND, OPTARG, HOME, TERM, _ and the locale names (LANG,
# LC_ALL and so on) are left out on purpose: they mean the same in bash and zsh.
ZSH_SPECIAL = set('''
    path PATH cdpath CDPATH fpath FPATH manpath MANPATH mailpath MAILPATH
    module_path MODULE_PATH fignore FIGNORE psvar PSVAR watch WATCH
    zsh_eval_context ZSH_EVAL_CONTEXT ZSH_SUBSHELL status pipestatus argv ARGC
    options functions functions_source aliases galiases saliases builtins
    commands reswords patchars dis_functions dis_functions_source dis_aliases
    dis_galiases dis_saliases dis_builtins dis_reswords dis_patchars
    parameters modules dirstack history historywords jobdirs jobstates
    jobtexts nameddirs userdirs usergroups funcstack functrace funcfiletrace
    funcsourcetrace keymaps widgets termcap terminfo prompt PROMPT PROMPT2
    PROMPT3 PROMPT4 PS1 PS2 PS3 PS4 SPROMPT histchars HISTCHARS HISTCMD
    HISTSIZE SAVEHIST NULLCMD READNULLCMD WORDCHARS KEYBOARD_HACK FUNCNEST
    TRY_BLOCK_ERROR TRY_BLOCK_INTERRUPT TTYIDLE UID EUID GID EGID USERNAME
    PPID SHLVL LINENO LINES COLUMNS RANDOM SECONDS
'''.split())
QUOTED = re.compile(r"'[^']*'|\"(?:[^\"\\]|\\.)*\"")
ASSIGNS = [re.compile(r) for r in (
    r'(?:^|[\s;(&|{`])([A-Za-z_]\w*)(?:\[[^]]*\])?\+?=',
    r'\$\{([A-Za-z_]\w*):?=',
    r'\(\(\s*([A-Za-z_]\w*)\s*(?:\+\+|--|[-+*/%]?=)',
    r'\(\(\s*(?:\+\+|--)([A-Za-z_]\w*)',
    r'\bprintf\s+-v\s+[\'"]?([A-Za-z_]\w*)',
)]
# These name variables in a list, so they are read with quoted text removed.
ASSIGN_LISTS = [re.compile(r) for r in (
    r'\b(?:local|typeset|declare|export|readonly|integer|float|unset)\b([^;&|)]*)',
    r'\bread\b([^;&|<)]*)',
    r'\bfor\s+([A-Za-z_]\w*)',
    r'\bgetopts\s+\S+\s+([A-Za-z_]\w*)',
)]
NOT_IN_ZSH = [(re.compile(r), why) for r, why in (
    (r'\bBASH_[A-Z]+|\bFUNCNAME\b', 'a bash-only variable'),
    (r'\$\{!', 'bash-only indirect expansion'),
    (r'\$\{\w+(?:\^|,|@[A-Z])', 'bash-only case or quoting expansion'),
    (r'\b(?:shopt|mapfile|readarray)\b', 'a bash-only command'),
    (r'\bread\s+(?:-\w+\s+)*-\w*a', 'read -a, which zsh spells read -A'),
    (r'(?<!\[)\[ [^]]*\\[<>]', "[ with \\< or \\>, which zsh does not have; use [[ ]]"),
    (r'\becho\b[^;&|]*\$', 'echo of a value: zsh expands backslashes in it; use printf'),
)]


# The second line of every block. zsh reads a person's start-up file first, so
# this drops their aliases, functions and hooks before they change a result.
SHIELD = """[ -z "${ZSH_VERSION:-}" ] || { unsetopt err_exit err_return; unalias -a; unfunction -m '*'; }"""
# zsh reads the whole block, aliases included, before it runs that line, so the
# commands people alias most are written with a backslash in the block itself.
ALIASABLE = re.compile(r'(?:^|[|;&(]|\bthen|\bif|!)\s*(git|grep|sed|cd) ')


def assigned_names(line):
    names = [n for r in ASSIGNS for n in r.findall(line)]
    bare = QUOTED.sub('', line)
    for r in ASSIGN_LISTS:
        for words in r.findall(bare):
            names += [w.split('=')[0].split('[')[0] for w in words.split() if not w.startswith('-')]
    return names


def lint_zsh(where, numbered):
    out = []
    for n, line in numbered:
        if line.lstrip().startswith('#'):
            continue
        for name in sorted(set(assigned_names(line)) & ZSH_SPECIAL):
            out.append(f'{where}:{n}: assigns {name}, a name zsh treats specially: {line.strip()}')
        for r, why in NOT_IN_ZSH:
            if r.search(line):
                out.append(f'{where}:{n}: {why}: {line.strip()}')
    return out


def helper_file(fn):
    return HELPERS.get(fn, 'an unknown helper file')


def blocks(text):
    lines = text.split('\n')
    i = 0
    while i < len(lines):
        m = FENCE.match(lines[i])
        if m:
            indent = m.group(1)
            j = i + 1
            body = []
            while j < len(lines) and lines[j].strip() != '```':
                body.append(lines[j][len(indent):] if lines[j].startswith(indent) else lines[j])
                j += 1
            yield i + 1, body
            i = j
        i += 1


def lint(path):
    out = []
    text = open(path, encoding='utf-8').read()
    for n, line in enumerate(text.split('\n'), 1):
        if DOLLAR_DIGIT.search(line):
            out.append(f'{path}:{n}: dollar-digit sequence (OpenCode rewrites it): {line.strip()}')
        if '<plugin-root>' in line:
            out.append(f'{path}:{n}: <plugin-root> placeholder: {line.strip()}')
        for ref in FILE_REF.findall(line):
            if ref in AGENTS:
                out.append(f'{path}:{n}: bare @{ref} (OpenCode turns it into an agent call at expansion time): {line.strip()}')
            elif ref and not ref.startswith('<'):
                out.append(f'{path}:{n}: an @ before a path (OpenCode 1 attaches that file or folder to the command): {line.strip()}')
    if text.count(RULE) != 1:
        out.append(f'{path}: the fresh-shell rule {RULE} appears {text.count(RULE)} times, want 1')
    for start, body in blocks(text):
        out += lint_zsh(path, enumerate(body, start + 1))
        where = f'{path}:{start}'
        if not body or not body[0].startswith('# Carried forward:'):
            out.append(f'{where}: block does not start with a "# Carried forward:" line')
            continue
        if len(body) < 2 or body[1].strip() != SHIELD:
            out.append(f"{where}: the second line does not drop a person's zsh aliases and functions")
        for line in body:
            if not line.lstrip().startswith('#') and ALIASABLE.search(line):
                out.append(f'{where}: a command a person may alias has no backslash: {line.strip()}')
        carried = set(re.findall(r'\b[A-Z_][A-Z0-9_]*\b', re.sub(r'\([^)]*\)', '', body[0])))
        code = [l for l in body[1:] if not l.lstrip().startswith('#') or l.startswith('#!')]
        joined = '\n'.join(body)
        resolver_at = next((k for k, l in enumerate(body) if l == RESOLVER_FIRST), None)
        uses_lib = any('$STI_LIB' in l for l in body)
        sti_lines = [(k, f) for k, l in enumerate(body) for f in STI_CALL.findall(l)]
        if (uses_lib or sti_lines) and resolver_at is None:
            out.append(f'{where}: uses the helpers but has no resolver')
        sourced = {}
        for k, l in enumerate(body):
            m = SOURCE.match(l)
            if m:
                sourced.setdefault(m.group(1), k)
                if resolver_at is None or k < resolver_at:
                    out.append(f'{where}: sources {m.group(1)} before resolving the helper dir')
        for k, fn in sti_lines:
            need = helper_file(fn)
            if need not in sourced or sourced[need] > k:
                out.append(f'{where}: calls {fn} without sourcing {need} earlier in the same block')
        assigned = set(ALWAYS_SET)
        for l in code:
            assigned.update(VAR_SET.findall(l))
            for m in READ_VARS.finditer(l):
                assigned.update(m.group(1).split())
        for l in code:
            for v in VAR_READ.findall(l):
                if v not in assigned and v not in carried:
                    out.append(f'{where}: reads {v}, which is neither assigned nor carried forward')
        for v in carried:
            if v in ('Carried', 'forward', 'none'):
                continue
            if not re.search(r':\s+"\$\{' + v + r':?\?', joined):
                out.append(f'{where}: carried value {v} has no ${{{v}?...}} check')
    return out


def lookup(body):
    '''The lines of a block that find the helpers, or nothing.'''
    if RESOLVER_FIRST not in body:
        return []
    found = body[body.index(RESOLVER_FIRST):]
    end = next((k for k, l in enumerate(found) if l.startswith('else echo ')), len(found) - 1)
    return found[:end + 1]


def lint_lookups(paths):
    first, out = None, []
    for p in paths:
        for start, body in blocks(open(p, encoding='utf-8').read()):
            text = lookup(body)
            first = first or text
            if text and text != first:
                out.append(f'{p}:{start}: looks for the helpers in another way than the first block')
    return out


if sys.argv[1:] == ['--special-names']:
    print('\n'.join(sorted(ZSH_SPECIAL)))
    sys.exit(0)
violations = []
for p in sys.argv[1:]:
    if p.endswith('.sh'):
        violations += lint_zsh(p, enumerate(open(p, encoding='utf-8').read().split('\n'), 1))
    else:
        violations += lint(p)
violations += lint_lookups([p for p in sys.argv[1:] if not p.endswith('.sh')])
print('\n'.join(violations))
sys.exit(1 if violations else 0)
PY

lint_ok() { # lint_ok <label> <file...>
  local label="$1"; shift
  local out
  if out="$(python3 "$TMP/lint.py" "$@" 2>&1)"; then ok "$label"; else no "$label" "$(printf '%s' "$out" | head -n 8 | tr '\n' ' ')"; fi
}
lint_catches() { # lint_catches <label> <needle> <file>
  local out
  out="$(python3 "$TMP/lint.py" "$3" 2>&1)"
  if [ $? -ne 0 ] && printf '%s' "$out" | grep -qF -- "$2"; then ok "$1"; else no "$1" "lint said: $out"; fi
}

printf 'Lint of the real command files\n'
lint_ok "lint: commands/ideate.md is clean" "$BUNDLE/commands/ideate.md"
lint_ok "lint: commands/stridify.md is clean" "$BUNDLE/commands/stridify.md"
if grep -qxF -- "    python3 '<STI_LIB>/validate_batch.py' \"<BATCH_TARGET_PATH>\"" "$BUNDLE/commands/stridify.md" && [ "$(grep -c 'python3 .*<STI_LIB>' "$BUNDLE/commands/stridify.md")" = "1" ]; then ok "lint: the saved recovery command quotes the helpers' folder"; else no "lint: the saved recovery command quotes the helpers' folder"; fi
lint_ok "lint: every block of both commands looks for the helpers with the same text" "$BUNDLE/commands/ideate.md" "$BUNDLE/commands/stridify.md"

# The helpers a command block sources, read from the blocks themselves.
SOURCED_HELPERS="$(sed -n 's|^ *\. "$STI_LIB/\([a-z_]*\.sh\)".*|\1|p' "$BUNDLE/commands/ideate.md" "$BUNDLE/commands/stridify.md" | sort -u)"
expect_helpers="draft.sh filename.sh"
if [ "$(printf '%s' "$SOURCED_HELPERS" | tr '\n' ' ')" = "$expect_helpers" ]; then ok "lint: the command blocks source $expect_helpers"; else no "lint: the command blocks source $expect_helpers" "found: $SOURCED_HELPERS"; fi
for helper in $SOURCED_HELPERS; do
  lint_ok "lint: lib/$helper works in zsh" "$BUNDLE/lib/$helper"
done

printf '\nThe lint catches planted defects\n'
RESOLVER_TEXT="$(sed -n '/^# Find the helpers:/,/^else echo/p' "$BUNDLE/commands/ideate.md" | head -n 7)"
plant() { # plant <name> <block body> — a command file with the rule and one block
  { printf '%s\n\n' '**Every bash call is a fresh shell.**'; printf '```bash\n%s\n```\n' "$2"; } > "$TMP/$1.md"
}
plant dollar "# Carried forward: none
printf '%s' x | awk '{print \$1}'"
lint_catches "lint: catches an awk positional field" "dollar-digit" "$TMP/dollar.md"
plant braced "# Carried forward: none
echo \"\${2}\""
lint_catches "lint: catches a braced positional parameter" "dollar-digit" "$TMP/braced.md"
plant escaped "# Carried forward: none
echo \"\\\$1\""
lint_catches "lint: catches a backslash-escaped one too (OpenCode still rewrites it)" "dollar-digit" "$TMP/escaped.md"
plant at_path "# Carried forward: none
\\sed 's/@/x/g' < a.txt"
lint_catches "lint: catches an @ that OpenCode 1 takes for the name of a folder" "an @ before a path" "$TMP/at_path.md"
plant placeholder "# Carried forward: none
. <plugin-root>/lib/filename.sh"
lint_catches "lint: catches <plugin-root>" "<plugin-root>" "$TMP/placeholder.md"
plant nosource "# Carried forward: TOPIC
: \"\${TOPIC?x}\"
$RESOLVER_TEXT
SLUG=\"\$(sti_slugify \"\$TOPIC\")\""
lint_catches "lint: catches a helper call with no source in the block" "without sourcing filename.sh" "$TMP/nosource.md"
plant wrongsource "# Carried forward: SLUG
: \"\${SLUG?x}\"
$RESOLVER_TEXT
. \"\$STI_LIB/filename.sh\" || exit 1
sti_draft_find .stride \"\$SLUG\""
lint_catches "lint: catches a draft helper sourced from the wrong file" "without sourcing draft.sh" "$TMP/wrongsource.md"
plant noresolver "# Carried forward: none
. \"\$STI_LIB/filename.sh\" || exit 1
sti_slugify x"
lint_catches "lint: catches a block with no resolver" "has no resolver" "$TMP/noresolver.md"
{ printf '%s\n\n' '**Every bash call is a fresh shell.**'
  printf '```bash\n%s\n%s\n```\n' '# Carried forward: none' "$RESOLVER_TEXT"
  printf '```bash\n%s\n%s\n```\n' '# Carried forward: none' "$(printf '%s\n' "$RESOLVER_TEXT" | sed '/XDG_CONFIG_HOME:-/d')"
} > "$TMP/twolookups.md"
lint_catches "lint: catches a block that looks for the helpers in another way" "in another way than the first block" "$TMP/twolookups.md"
plant uncarried "# Carried forward: none
echo \"\$TARGET_PATH\""
lint_catches "lint: catches a value read but never carried forward" "reads TARGET_PATH" "$TMP/uncarried.md"
plant unchecked "# Carried forward: SLUG
echo \"\$SLUG\""
lint_catches "lint: catches a carried value with no check" "has no" "$TMP/unchecked.md"
plant nocarry "echo hi"
lint_catches "lint: catches a block with no Carried forward line" "Carried forward" "$TMP/nocarry.md"
printf '%s\n\n```bash\n```\n' '**Every bash call is a fresh shell.**' > "$TMP/emptyblock.md"
lint_catches "lint: an empty command block is named, not a crash" "does not start with a" "$TMP/emptyblock.md"
printf '%s\n\nThen dispatch @requirements-decomposer with the prompt.\n' '**Every bash call is a fresh shell.**' > "$TMP/atref.md"
lint_catches "lint: catches a bare @agent reference" "bare @requirements-decomposer" "$TMP/atref.md"
printf '%s\n\nNever use `@requirements-decomposer`; call the task tool.\n' '**Every bash call is a fresh shell.**' > "$TMP/atref-ok.md"
lint_ok "lint: a backticked @agent name is left alone" "$TMP/atref-ok.md"
printf '```bash\n# Carried forward: none\necho hi\n```\n' > "$TMP/norule.md"
lint_catches "lint: catches a file without the fresh-shell rule" "appears 0 times" "$TMP/norule.md"

# The zsh rules, on a copy of a real helper and in a command block.
plant_helper() { # plant_helper <name> <line> — filename.sh plus a function holding the line
  { cat "$BUNDLE/lib/filename.sh"; printf '\nplanted() {\n  %s\n}\n' "$2"; } > "$TMP/$1.sh"
}
n=0
while IFS='|' read -r name line; do
  n=$(( n + 1 ))
  plant_helper "special$n" "$line"
  lint_catches "lint: a helper that has [$line] is refused" "assigns $name," "$TMP/special$n.sh"
done <<'PLANTS'
path|local path="$1"
status|status=0
argv|argv=(a b)
path|local dir="${1:-}" path
options|read -r options
commands|for commands in a b; do :; done
functions|IFS=, read -r name functions <<EOT
aliases|: "${aliases:=x}"
SECONDS|(( SECONDS = 0 ))
PLANTS
while IFS='@' read -r needle line; do
  n=$(( n + 1 ))
  plant_helper "bashism$n" "$line"
  lint_catches "lint: a helper that has [$line] is refused" "$needle" "$TMP/bashism$n.sh"
done <<'PLANTS'
use [[ ]]@if [ "$f" \> "$latest" ]; then :; fi
use printf@echo "no such file: $f" >&2
read -A@read -r -a words
bash-only variable@dir="${BASH_SOURCE%/*}"
indirect expansion@value="${!name}"
case or quoting@value="${name^^}"
bash-only command@shopt -s nullglob
PLANTS
plant special-block "# Carried forward: none
status=0"
lint_catches "lint: a command block that assigns status is refused" "assigns status," "$TMP/special-block.md"
plant noshield "# Carried forward: none
true"
lint_catches "lint: a command block that keeps the person's zsh functions is refused" "does not drop a person's zsh aliases" "$TMP/noshield.md"
while IFS= read -r line; do
  n=$(( n + 1 ))
  plant "aliased$n" "# Carried forward: none
$line"
  lint_catches "lint: a command block with [$line] is refused" "has no backslash" "$TMP/aliased$n.md"
done <<'PLANTS'
git status
X="$(cd "$HOME" && pwd)"
if grep -q x y; then :; fi
printf x | sed s/x/y/
PLANTS
plant_helper harmless 'local file_path="a path = b" base; printf "status=%s\n" "$base"'
lint_ok "lint: the words path and status inside a string are left alone" "$TMP/harmless.sh"
if [ -n "$STI_ZSH" ]; then
  # Ask zsh itself, so a name a newer zsh adds cannot be missed. It lists the
  # locale names only when they are set, so set them all.
  python3 "$TMP/lint.py" --special-names > "$TMP/listed"
  printf '%s\n' IFS OPTIND OPTARG HOME TERM _ LANG LC_ALL LC_COLLATE LC_CTYPE LC_MESSAGES LC_NUMERIC LC_TIME >> "$TMP/listed"
  env -i PATH="$PATH" HOME="$HOME" TERM=dumb LANG=C LC_ALL=C LC_COLLATE=C LC_CTYPE=C LC_MESSAGES=C LC_NUMERIC=C LC_TIME=C \
    "$STI_ZSH" -f -c 'zmodload zsh/parameter; print -rl -- ${(k)parameters[(R)*special*]}' | grep -E '^[A-Za-z_][A-Za-z0-9_]*$' > "$TMP/zsh-says"
  MISSED="$(grep -vxFf "$TMP/listed" "$TMP/zsh-says" | tr '\n' ' ')"
  if [ "$(grep -c . "$TMP/zsh-says")" -gt 50 ] && [ -z "$MISSED" ]; then ok "lint: knows every name this zsh calls special"; else no "lint: knows every name this zsh calls special" "missing: $MISSED"; fi
else
  printf 'SKIP  zsh is not installed, so the list of special names was not compared with it\n'
fi

# --- what the text tells the model and the person ----------------------------

cat > "$TMP/words.py" <<'PY'
'''Lint what the shipped text says about OpenCode's tools. Prints one line per violation.

Usage: words.py <command|skill|agents|readme> <file>
'''
import re
import sys

NOTE = '### Tool names in OpenCode 1 and OpenCode 2'
# OpenCode 1's name for a tool, and the name in OpenCode 2 that must be near it.
NAMES = [
    (re.compile(r'`bash`'), re.compile(r'`shell`'), 'bash', 'shell'),
    (re.compile(r'`task`|\btask tool\b|subagent_type'), re.compile(r'`subagent`'), 'task', 'subagent'),
]
DISPATCH = re.compile(r'`subagent_type: "([a-z-]+)"`')
LIVE_MARK = re.compile(r'!`')


def sections(lines):
    out, start, fence = [], 0, None
    for n, line in enumerate(lines + ['# end']):
        mark = re.match(r'\s*(`{3,})', line)
        if mark and fence is None:
            fence = mark.group(1)
        elif mark and line.strip() == fence:
            fence = None
        elif fence is None and re.match(r'#{1,6} ', line) and n:
            out.append((start, lines[start:n]))
            start = n
    return out


def lint(kind, text):
    lines, out = text.split('\n'), []
    say = lambda n, why: out.append(f'{n + 1}: {why}: {lines[n].strip()[:120]}')
    for n, line in enumerate(lines):
        if re.search(r'\$\{?[0-9]', line):
            say(n, 'dollar-digit sequence')
        if LIVE_MARK.search(line):
            say(n, 'a shell mark that OpenCode would run')
    if kind != 'readme':
        note = lines.index(NOTE) if NOTE in lines else len(lines)
        end = next((n for n in range(note + 1, len(lines)) if lines[n].startswith('#')), len(lines))
        table = [line for line in lines[note:end] if line.startswith('|')]
        for old, new, v1, v2 in NAMES:
            if kind == 'command' and not any(old.search(row) and new.search(row) for row in table):
                out.append(f'the note at its top does not give both names of {v1}')
            if not old.search(text) or not new.search(text):
                out.append(f'does not name both {v1} and {v2}')
            for n, line in enumerate(lines[:note]):
                if old.search(line) and not new.search(line):
                    say(n, f'names {v1} without {v2}, and no note is above it')
    starts = 0
    for start, body in sections(lines) if kind in ('command', 'skill') else []:
        for n, line in enumerate(body, start):
            for agent in DISPATCH.findall(line):
                starts += 1
                if not ('`task` tool' in line and '`subagent` tool' in line and f'`agent: "{agent}"`' in line):
                    say(n, f'starts {agent} without both tools and both fields')
                said = '\n'.join(body).lower()
                for need in ('working in the background', 'end your turn', 'later message'):
                    if need not in said:
                        say(n, f'starts {agent} and does not say "{need}"')
    if kind in ('command', 'skill') and not starts:
        out.append('starts no agent')
    if kind == 'command':
        for need in ('Do not sleep, poll', 'not a failure', 'go on waiting', 'offers neither `task` nor `subagent`',
                     'somebody stopped the agent: do not start it again'):
            if need not in text:
                out.append(f'does not say "{need}"')
    if kind in ('command', 'skill') and not ('is the call\'s own error' in text and 'so do not wait for one' in text):
        out.append('does not say that a failed call has no later message')
    if kind != 'skill':
        warning = [line for _, body in sections(lines) for line in ['\n'.join(body)] if 'exclamation mark directly followed by text in backquotes' in line]
        for need in ('without asking', 'before', 'in a file and give', 'later message', 'mail'):
            if not any(need in body for body in warning):
                out.append(f'its warning about shell marks does not hold "{need}"')
    return out


def lint_retry(text):
    '''The rules of /stridify's retry step and of its fallback.'''
    out = []
    step = text[text.index('\n### Step 7: '):text.index('\n### Step 7.5')]
    for need in (
        'that is not a failed attempt',
        'A dispatch and its later result are one attempt together',
        'Never start a second requirements-decomposer before the result of the first is there',
        'it is never a way to wait for an agent that is still working',
        'Only a first reply that does not say so ends the attempt at once',
        'with `state="cancelled"` | stopped | Somebody stopped the agent on purpose. **Do NOT dispatch again**',
        'with `state="error"` whose text names none of the causes above',
        '| unexplained | Dispatch once more, at once. If that attempt ends the same way, go to Step 7.5. |',
    ):
        if need not in step:
            out.append(f'the retry step does not say "{need}"')
    if 'Never reach it while an agent is still working' not in text[text.index('\n### Step 7.5'):]:
        out.append('the fallback may run while an agent is working')
    return out


kind, path = sys.argv[1:]
text = open(path, encoding='utf-8').read()
violations = lint(kind, text) + (lint_retry(text) if '\n### Step 7.5' in text else [])
print('\n'.join(violations))
sys.exit(1 if violations else 0)
PY

printf '\nThe text works for OpenCode 1 and OpenCode 2\n'
SKILL="$BUNDLE/skills/stride-ideation/SKILL.md"
words_ok() { # words_ok <kind> <file> <label>
  local out
  if out="$(python3 "$TMP/words.py" "$1" "$2" 2>&1)"; then ok "$3"; else no "$3" "$(printf '%s' "$out" | head -n 6 | tr '\n' ' ')"; fi
}
words_ok command "$BUNDLE/commands/ideate.md" "text: /ideate gives both tool names, waits for a background answer and warns about shell marks"
words_ok command "$BUNDLE/commands/stridify.md" "text: /stridify does too, and a first reply without the agent's text is not a failed attempt"
words_ok skill "$SKILL" "text: the skill gives both tool names and waits for a background answer"
words_ok agents "$BUNDLE/AGENTS.md" "text: AGENTS.md gives both tool names and warns about shell marks"
words_ok readme "$BUNDLE/README.md" "text: the README warns about shell marks and gives the two safe ways"

words_catch() { # words_catch <kind> <file> <text> <its replacement> <needle> — a copy with every <text> replaced must be refused
  local copy="$TMP/words-copy.md" out label="text: refuses ${2##*/} with [$3] changed to [$4]"
  if ! python3 -c 'import sys
src, dst, old, new = sys.argv[1:]
text = open(src, encoding="utf-8").read()
if old not in text: sys.exit(1)
open(dst, "w", encoding="utf-8").write(text.replace(old, new))' "$2" "$copy" "$3" "$4"; then no "$label" "the file does not hold that text"; return; fi
  out="$(python3 "$TMP/words.py" "$1" "$copy" 2>&1)"
  if [ $? -ne 0 ] && printf '%s' "$out" | grep -qF -- "$5"; then ok "$label"; else no "$label" "it said: $out"; fi
}
while IFS='@' read -r kind file old new needle; do
  words_catch "$kind" "$BUNDLE/$file" "$old" "$new" "$needle"
done <<'PLANTS'
command@commands/ideate.md@| `bash` | `shell` |@| `bash` | `bash` |@does not give both names of bash
command@commands/stridify.md@`subagent`, with the agent's name@`task`, with the agent's name@does not give both names of task
command@commands/ideate.md@### Tool names in OpenCode 1 and OpenCode 2@### Tools@no note is above it
skill@skills/stride-ideation/SKILL.md@(`shell` in OpenCode 2)@@names bash without shell
skill@skills/stride-ideation/SKILL.md@`subagent` tool with@`task` tool with@without both tools and both fields
command@commands/stridify.md@`agent: "requirements-decomposer"`@that name@without both tools and both fields
command@commands/ideate.md@end your turn and go on@go on@does not say "end your turn"
skill@skills/stride-ideation/SKILL.md@working in the background@done@does not say "working in the background"
command@commands/ideate.md@Do not sleep, poll@Sleep, poll@does not say "Do not sleep, poll"
command@commands/ideate.md@offers neither `task` nor `subagent`@is old@offers neither
command@commands/stridify.md@that is not a failed attempt@that is a failed attempt@not a failed attempt
command@commands/stridify.md@Never start a second requirements-decomposer@Start a second requirements-decomposer@Never start a second
command@commands/stridify.md@Only a first reply that does not say so@A first reply@Only a first reply
command@commands/stridify.md@**Do NOT dispatch again**@Dispatch again@stopped
command@commands/stridify.md@a result with `state="error"` whose text@a result whose text@names none of the causes
command@commands/ideate.md@do not start it again@start it again@somebody stopped the agent
command@commands/ideate.md@so do not wait for one@so wait@a failed call has no later message
skill@skills/stride-ideation/SKILL.md@is the call's own error@is odd@a failed call has no later message
command@commands/ideate.md@in a file and give@somewhere and give@does not hold "in a file and give"
command@commands/stridify.md@in a file and give@somewhere and give@does not hold "in a file and give"
command@commands/stridify.md@Never reach it while@Reach it while@while an agent is working
command@commands/stridify.md@an exclamation mark directly followed by@a mark and@its warning about shell marks
readme@README.md@in a later message@soon@does not hold "later message"
agents@AGENTS.md@without asking. Never@Never@does not hold "without asking"
readme@README.md@as in `/ideate --input notes.md`@as in !`cat notes.md`@a shell mark that OpenCode would run
PLANTS

# --- agent prompts: every json example parses ----------------------------------

printf '\nAgent prompt json examples parse\n'
for agent in "$BUNDLE"/agents/*.md; do
  if out="$(python3 - "$agent" <<'PY' 2>&1
import json, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
for n, block in enumerate(re.findall(r"```json\n(.*?)```", text, re.S), 1):
    try:
        json.loads(block)
    except ValueError as exc:
        sys.exit(f"block {n}: {exc}")
PY
)"; then ok "agents: every json block in $(basename "$agent") parses (a model copying it emits valid JSON)"; else no "agents: a json block in $(basename "$agent") does not parse" "$out"; fi
done

# --- OpenCode's template expansion ------------------------------------------

printf "\nOpenCode's template expansion leaves the files unchanged\n"
cat > "$TMP/expand.py" <<'PY'
import re
import sys

# OpenCode replaces each dollar-sign-plus-digit with the matching argument
# (empty when there is none). Mirror that, with arguments from argv.
src, dst, args = sys.argv[1], sys.argv[2], sys.argv[3:]
text = open(src, encoding='utf-8').read()
out = re.sub(r'\$(\d+)', lambda m: args[int(m.group(1)) - 1] if 0 < int(m.group(1)) <= len(args) else '', text)
open(dst, 'w', encoding='utf-8').write(out)
PY
for f in ideate stridify; do
  python3 "$TMP/expand.py" "$BUNDLE/commands/$f.md" "$TMP/expanded-$f.md" docs/x-requirements.md --goal 2
  if cmp -s "$BUNDLE/commands/$f.md" "$TMP/expanded-$f.md"; then
    ok "expansion: $f.md is byte-identical after expanding with 'docs/x-requirements.md --goal 2'"
  else
    no "expansion: $f.md changed under expansion" "$(diff "$BUNDLE/commands/$f.md" "$TMP/expanded-$f.md" | head -n 4 | tr '\n' ' ')"
  fi
done

# --- extract the fragments from the EXPANDED files --------------------------

cat > "$TMP/extract.py" <<'PY'
"""Write each fenced bash block to <out>/<prefix>-step<N>-<k>.sh."""
import os
import re
import sys

src, out, prefix = sys.argv[1:4]
step, seen = 'none', {}
lines = open(src, encoding='utf-8').read().split('\n')
i = 0
while i < len(lines):
    h = re.match(r'^### Step ([0-9.]+[a-z]?)\b', lines[i])
    if h:
        step = h.group(1)
    m = re.match(r'^(\s*)```bash\s*$', lines[i])
    if m:
        indent, body, j = m.group(1), [], i + 1
        while j < len(lines) and lines[j].strip() != '```':
            body.append(lines[j][len(indent):] if lines[j].startswith(indent) else lines[j])
            j += 1
        seen[step] = seen.get(step, 0) + 1
        with open(os.path.join(out, f'{prefix}-step{step}-{seen[step]}.sh'), 'w', encoding='utf-8') as fp:
            fp.write('\n'.join(body) + '\n')
        i = j
    i += 1
PY
mkdir -p "$TMP/frags"
python3 "$TMP/extract.py" "$TMP/expanded-ideate.md" "$TMP/frags" ideate
python3 "$TMP/extract.py" "$TMP/expanded-stridify.md" "$TMP/frags" stridify

# --- scratch project with a project-local install ---------------------------

PROJ="$TMP/project repo"
FAKEHOME="$TMP/empty home"
mkdir -p "$PROJ" "$FAKEHOME" "$TMP/bin"
git -C "$PROJ" init -q
git -C "$PROJ" config user.email t@example.com
git -C "$PROJ" config user.name tester
git -C "$PROJ" commit -q --allow-empty -m init
mkdir -p "$PROJ/.opencode/stride-ideation"
cp -R "$BUNDLE/lib" "$PROJ/.opencode/stride-ideation/lib"
cp -R "$BUNDLE/fixtures" "$PROJ/.opencode/stride-ideation/fixtures"

# Fake curl for the Step 9 fragment: answers 201 with a created-goal body.
cat > "$TMP/bin/curl" <<'EOF'
#!/usr/bin/env bash
out=""
while [ "$#" -gt 0 ]; do
  case "$1" in -o) out="$2"; shift ;; esac
  shift
done
cat > /dev/null
printf '{"success":true,"goals":[{"goal":{"identifier":"G7","title":"Dark mode"},"child_tasks":[{"identifier":"W70","title":"Toggle"}]}]}' > "$out"
printf '201'
EOF
chmod +x "$TMP/bin/curl"
printf -- '- **API URL:** `https://stride.example`\n- **API Token:** `stride_dev_TEMPLATES_TEST_0000`\n' > "$TMP/auth.md"

# run_frag <fragment> [NAME=value ...] — runs one fragment in a brand-new
# shell with nounset on (fragment_command in lib/both_shells.sh picks bash or
# zsh) from $RUN_DIR (default: the project), with the carried values
# prepended as single-quoted assignments. $RUN_XDG, when set, is the shell's
# XDG_CONFIG_HOME; otherwise it has none. Leaves $OUT, $ERR,
# $RC, and CARRY_<NAME> for each "carry: NAME=value" line printed.
run_frag() {
  local frag="$TMP/frags/$1" stale; shift
  # Forget every value an earlier fragment carried, so an assertion can only
  # pass on what THIS fragment printed.
  for stale in ${!CARRY_@}; do unset "$stale"; done
  if [ ! -f "$frag" ]; then no "fragment $(basename "$frag") exists"; RC=99; OUT=""; ERR=""; return; fi
  local script="$TMP/run.sh" kv name val
  : > "$script"
  for kv in "$@"; do
    name="${kv%%=*}"; val="${kv#*=}"
    printf "%s='%s'\n" "$name" "$(printf '%s' "$val" | sed "s/'/'\\\\''/g")" >> "$script"
  done
  cat "$frag" >> "$script"
  fragment_command "$script"
  if [ -n "${RUN_XDG+set}" ]; then FRAG_CMD=(env "XDG_CONFIG_HOME=$RUN_XDG" "${FRAG_CMD[@]}"); fi
  OUT="$(cd "${RUN_DIR:-$PROJ}" && env -i PATH="$TMP/bin:$PATH" HOME="${RUN_HOME:-$FAKEHOME}" \
    STRIDE_AUTH_FILE="$TMP/auth.md" "${FRAG_CMD[@]}" 2> "$TMP/err")"
  RC=$?
  ERR="$(cat "$TMP/err")"
  while IFS= read -r line; do
    case "$line" in
      carry:\ *=*) name="${line#carry: }"; name="${name%%=*}"; val="${line#carry: *=}"; printf -v "CARRY_$name" '%s' "$val" ;;
    esac
  done <<< "$OUT"
}
expect_rc() { if [ "$RC" = "$2" ]; then ok "$1"; else no "$1" "rc=$RC want $2; stderr: $(printf '%s' "$ERR" | head -c 300)"; fi; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
expect_has() { if printf '%s' "$2" | grep -qF -- "$3"; then ok "$1"; else no "$1" "missing [$3] in: $(printf '%s' "$2" | head -c 300)"; fi; }

# stamp <batch> <out> [<python>] — Step 8b's author on every goal of a batch,
# and then one more change to it.
stamp() {
  python3 -c 'import json,sys
b = json.load(open(sys.argv[1]))
for goal in b["goals"]: goal["created_by_agent"] = "Test Agent"
exec(sys.argv[3])
json.dump(b, open(sys.argv[2], "w"), indent=2)' "$1" "$2" "${3:-pass}"
}

# --- Step 1 of both commands: is there a repository? ----------------------------

printf '\nBoth commands stop before the first question without a git repository\n'
ANY="$TMP/any repo"
mkdir -p "$TMP/no repo" "$ANY/sub folder"
git init -q --bare "$TMP/bare repo"
git -C "$ANY" init -q
for f in ideate stridify; do
  RUN_DIR="$ANY" run_frag "$f-step1-1.sh"
  expect_eq "$f Step 1: a new repository without a commit passes, without a word" "$RC [$OUT$ERR]" "0 []"
done
git -C "$ANY" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
git -C "$ANY" worktree add -q --detach "$TMP/linked tree"
for f in ideate stridify; do
  for where in "no repo" "bare repo" "any repo/.git"; do
    RUN_DIR="$TMP/$where" run_frag "$f-step1-1.sh"
    expect_rc "$f Step 1: stops in '$where'" 1
    expect_eq "$f Step 1: gives one message in '$where'" "$OUT$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" "1"
    expect_has "$f Step 1: names the command and what to do in '$where'" "$ERR" "stride-ideation: /$f commits the"
    expect_has "$f Step 1: names git init in '$where'" "$ERR" "or run git init here first, then run /$f again."
  done
  for where in "any repo" "any repo/sub folder" "linked tree"; do
    RUN_DIR="$TMP/$where" run_frag "$f-step1-1.sh"
    expect_eq "$f Step 1: passes in '$where', without a word" "$RC [$OUT$ERR]" "0 []"
  done
  expect_eq "$f Step 1: the check is the command's first block" "$(grep -A 3 -m 1 '^ *```bash$' "$BUNDLE/commands/$f.md" | grep -c 'is-inside-work-tree')" "1"
done
expect_eq "Step 1 makes nothing in a folder without a repository" "$(ls -A "$TMP/no repo")" ""

# --- /ideate, fresh session -----------------------------------------------------

printf '\n/ideate fragments, fresh session, each in a brand-new shell\n'
run_frag ideate-step2-1.sh
expect_rc "ideate Step 2: runs" 0
TS="${CARRY_SESSION_TS:-}"
if printf '%s' "$TS" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{6}$'; then ok "ideate Step 2: prints carry SESSION_TS"; else no "ideate Step 2: SESSION_TS shape" "$TS"; fi

run_frag ideate-step3-1.sh "CONTINUE_PATH=" "TOPIC=Bob's idea: dark mode!"
expect_rc "ideate Step 3: runs under set -u with CONTINUE_PATH empty" 0
expect_eq "ideate Step 3: slugifies a topic with a quote and punctuation" "${CARRY_SLUG:-}" "bob-s-idea-dark-mode"
run_frag ideate-step3-1.sh "TOPIC=x"
expect_rc "ideate Step 3: stops when CONTINUE_PATH was not carried" 1
expect_has "ideate Step 3: names the missing value" "$ERR" "CONTINUE_PATH was not carried forward"

run_frag ideate-step4-1.sh "SESSION_TS=$TS" "SLUG=bob-s-idea-dark-mode" "CONTINUE_PATH="
expect_rc "ideate Step 4: runs" 0
expect_eq "ideate Step 4: carries TARGET_PATH" "${CARRY_TARGET_PATH:-}" "docs/ideation/$TS-bob-s-idea-dark-mode-requirements.md"
run_frag ideate-step4-1.sh "SESSION_TS=$TS" "CONTINUE_PATH="
expect_rc "ideate Step 4: stops without SLUG" 1
expect_has "ideate Step 4: says SLUG was not carried" "$ERR" "SLUG was not carried forward"
TARGET="docs/ideation/$TS-bob-s-idea-dark-mode-requirements.md"

run_frag ideate-step4d-1.sh "SESSION_TS=$TS" "SLUG=bob-s-idea-dark-mode"
expect_rc "ideate Step 4d: runs with no draft" 0
expect_eq "ideate Step 4d: no existing draft" "${CARRY_EXISTING_DRAFT-unset}" ""
expect_eq "ideate Step 4d: fresh draft path" "${CARRY_FRESH_DRAFT_PATH:-}" ".stride/$TS-bob-s-idea-dark-mode-draft.md"
expect_eq "ideate Step 4d: makes .stride/ ignore itself" "$(cat "$PROJ/.stride/.gitignore" 2>/dev/null)" "*"
printf 'draft prose\n' > "$PROJ/.stride/$TS-bob-s-idea-dark-mode-draft.md"
expect_eq "ideate Step 4d: a draft never shows in git status" "$(git -C "$PROJ" status --porcelain --untracked-files=all -- .stride)" ""
rm -f "$PROJ/.stride/$TS-bob-s-idea-dark-mode-draft.md"
mkdir -p "$PROJ/.stride"
printf 'old draft\n' > "$PROJ/.stride/2026-01-01T000000-bob-s-idea-dark-mode-draft.md"
run_frag ideate-step4d-1.sh "SESSION_TS=$TS" "SLUG=bob-s-idea-dark-mode"
expect_eq "ideate Step 4d: finds an unfinished same-slug draft" "${CARRY_EXISTING_DRAFT:-}" ".stride/2026-01-01T000000-bob-s-idea-dark-mode-draft.md"
printf 'newer draft\n' > "$PROJ/.stride/2026-02-01T000000-bob-s-idea-dark-mode-draft.md"
run_frag ideate-step4d-1.sh "SESSION_TS=$TS" "SLUG=bob-s-idea-dark-mode"
expect_eq "ideate Step 4d: offers the newer of two unfinished drafts" "${CARRY_EXISTING_DRAFT:-}" ".stride/2026-02-01T000000-bob-s-idea-dark-mode-draft.md"
rm -f "$PROJ/.stride/2026-02-01T000000-bob-s-idea-dark-mode-draft.md"
run_frag ideate-step4d-2.sh "EXISTING_DRAFT=.stride/2026-01-01T000000-bob-s-idea-dark-mode-draft.md"
expect_rc "ideate Step 4d start-fresh: runs" 0
if [ ! -e "$PROJ/.stride/2026-01-01T000000-bob-s-idea-dark-mode-draft.md" ]; then ok "ideate Step 4d start-fresh: discards the old draft"; else no "ideate Step 4d start-fresh: old draft still there"; fi

run_frag ideate-step7-1.sh "SESSION_TS=$TS" "SLUG=bob-s-idea-dark-mode" "TARGET_PATH=$TARGET"
expect_rc "ideate Step 7: runs" 0
expect_eq "ideate Step 7: keeps an untaken TARGET_PATH" "${CARRY_TARGET_PATH:-}" "$TARGET"
mkdir -p "$PROJ/docs/ideation"
printf 'someone else\n' > "$PROJ/$TARGET"
run_frag ideate-step7-1.sh "SESSION_TS=$TS" "SLUG=bob-s-idea-dark-mode" "TARGET_PATH=$TARGET"
expect_eq "ideate Step 7: moves to a fresh path when TARGET_PATH was taken" "${CARRY_TARGET_PATH:-}" "docs/ideation/$TS-bob-s-idea-dark-mode-requirements-2.md"
expect_eq "ideate Step 7: never touches the existing file" "$(cat "$PROJ/$TARGET")" "someone else"
rm -f "$PROJ/$TARGET"

printf '# Doc\n' > "$PROJ/$TARGET"
printf 'draft\n' > "$PROJ/.stride/$TS-bob-s-idea-dark-mode-draft.md"
run_frag ideate-step9-1.sh "TARGET_PATH=$TARGET" "SLUG=bob-s-idea-dark-mode" "CONTINUE_PATH=" "DRAFT_PATH=.stride/$TS-bob-s-idea-dark-mode-draft.md"
expect_rc "ideate Step 9: commits" 0
expect_eq "ideate Step 9: commit subject" "$(git -C "$PROJ" log -1 --format=%s)" "stride-ideation: requirements for bob-s-idea-dark-mode"
expect_eq "ideate Step 9: commits only the doc" "$(git -C "$PROJ" show --name-only --format= HEAD)" "$TARGET"
if [ ! -e "$PROJ/.stride/$TS-bob-s-idea-dark-mode-draft.md" ]; then ok "ideate Step 9: clears the draft after the commit"; else no "ideate Step 9: draft left behind"; fi

printf '\n/ideate --continue\n'
run_frag ideate-step3-1.sh "CONTINUE_PATH=$TARGET" "TOPIC="
expect_eq "ideate Step 3 --continue: inherits the slug" "${CARRY_SLUG:-}" "bob-s-idea-dark-mode"
run_frag ideate-step4-1.sh "SESSION_TS=$TS" "SLUG=bob-s-idea-dark-mode" "CONTINUE_PATH=$TARGET"
expect_rc "ideate Step 4 --continue: runs" 0
expect_eq "ideate Step 4 --continue: never targets the source doc" "${CARRY_TARGET_PATH:-}" "docs/ideation/$TS-bob-s-idea-dark-mode-requirements-2.md"

# --- /stridify -------------------------------------------------------------------

printf '\n/stridify fragments, each in a brand-new shell\n'
REQ="docs/ideation/2026-05-12T120000-dark-mode-toggle-requirements.md"
cp "$BUNDLE/fixtures/2026-05-12T120000-dark-mode-toggle-requirements.md" "$PROJ/$REQ"
printf '\n## Decomposition seams\n\n1. **Kanban app** — owns the contract\n2. **Stride plugin** — adapter\n3. **Docs site** — guides\n4. **CLI** — flags\n' >> "$PROJ/$REQ"
git -C "$PROJ" add "$REQ" && git -C "$PROJ" commit -q -m "add req"

printf '\n/stridify --batch (Step 1b)\n'
mkdir -p "$PROJ/batches"
cp "$BUNDLE/fixtures/2026-05-12T120000-dark-mode-toggle-stride-batch.json" "$PROJ/batches/ok batch.json"
run_frag stridify-step1b-1.sh "BATCH_PATH=batches/ok batch.json"
expect_rc "stridify Step 1b: a valid batch passes validation" 0
expect_has "stridify Step 1b: warns that re-shipping creates duplicates" "$ERR" "shipping it again creates every goal and task a second time"
run_frag stridify-step1b-1.sh "BATCH_PATH=batches/missing.json"
expect_rc "stridify Step 1b: a missing batch file stops" 1
expect_has "stridify Step 1b: names the missing file" "$ERR" "batch JSON not found at batches/missing.json"
printf '{"tasks": []}' > "$PROJ/batches/bad.json"
run_frag stridify-step1b-1.sh "BATCH_PATH=batches/bad.json"
expect_rc "stridify Step 1b: an invalid batch stops before anything is sent" 1
expect_has "stridify Step 1b: surfaces the validator's message" "$ERR" "root key 'tasks'"
run_frag stridify-step1b-1.sh "BATCH_PATH=-rf.json"
expect_rc "stridify Step 1b: a path starting with '-' is refused" 1
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["decomposition_notes"]="pasted: stride_dev_TEMPLATES_TEST_0000"; json.dump(d, open(sys.argv[2], "w"))' "$PROJ/batches/ok batch.json" "$PROJ/batches/token.json"
run_frag stridify-step1b-1.sh "BATCH_PATH=batches/token.json"
expect_rc "stridify Step 1b: a batch carrying the API token is refused before the preview" 1
if printf '%s' "$OUT$ERR" | grep -qF 'stride_dev_TEMPLATES_TEST_0000'; then no "stridify Step 1b: the refused token is never printed"; else ok "stridify Step 1b: the refused token is never printed"; fi
mkdir -p "$TMP/outside"
cp "$PROJ/batches/ok batch.json" "$TMP/outside/elsewhere.json"
run_frag stridify-step1b-1.sh "BATCH_PATH=$TMP/outside/elsewhere.json"
expect_rc "stridify Step 1b: a batch file outside the repository is accepted" 0

run_frag stridify-step2-1.sh "REQUIREMENTS_PATH=$REQ"
expect_rc "stridify Step 2.3 section gate: a complete doc passes" 0
printf '# Thin\n\n## Problem\n\np\n\n## Goal\n\ng\n' > "$PROJ/docs/ideation/thin-requirements.md"
run_frag stridify-step2-1.sh "REQUIREMENTS_PATH=docs/ideation/thin-requirements.md"
expect_rc "stridify Step 2.3 section gate: a doc missing sections stops" 1
expect_has "stridify Step 2.3 section gate: names the missing sections" "$ERR" "missing required section(s): Outcome, Assumptions, Constraints, Non-goals, Success metrics"
run_frag stridify-step2-2.sh "REQUIREMENTS_PATH=$REQ" "GOAL_ARG="
expect_rc "stridify Step 2 advisory: runs and never fails" 0
expect_has "stridify Step 2 advisory: counts 4 surfaces" "$ERR" "enumerates 4 surfaces"
printf '# B\n\n## Decomposition seams\n\n- **One** — a\n- **Two** — b\n  - nested note\n- **Three** — c\n- **Four** — d\n' > "$PROJ/docs/ideation/bulleted-requirements.md"
run_frag stridify-step2-2.sh "REQUIREMENTS_PATH=docs/ideation/bulleted-requirements.md" "GOAL_ARG="
expect_has "stridify Step 2 advisory: counts bulleted seams the resolver accepts" "$ERR" "enumerates 4 surfaces"
printf '# M\n\n## Decomposition seams\n\n1. **One** — a\n2. **Two** — b\n3. **Three** — c\n\nShared:\n- **X** — n\n- **Y** — n\n- **Z** — n\n- **W** — n\n' > "$PROJ/docs/ideation/mixed-requirements.md"
run_frag stridify-step2-2.sh "REQUIREMENTS_PATH=docs/ideation/mixed-requirements.md" "GOAL_ARG="
expect_eq "stridify Step 2 advisory: secondary bullets do not inflate the count (stays quiet at 3)" "$ERR" ""

run_frag stridify-step2b-1.sh "REQUIREMENTS_PATH=$REQ" "GOAL_ARG=2"
expect_rc "stridify Step 2b: resolves --goal 2" 0
expect_eq "stridify Step 2b: GOAL_INDEX" "${CARRY_GOAL_INDEX:-}" "2"
expect_eq "stridify Step 2b: GOAL_NAME" "${CARRY_GOAL_NAME:-}" "Stride plugin"
expect_eq "stridify Step 2b: GOAL_SLUG" "${CARRY_GOAL_SLUG:-}" "stride-plugin"
run_frag stridify-step2b-1.sh "REQUIREMENTS_PATH=$REQ" "GOAL_ARG=docs site"
expect_eq "stridify Step 2b: resolves a goal by name" "${CARRY_GOAL_INDEX:-}" "3"
run_frag stridify-step2b-1.sh "REQUIREMENTS_PATH=$REQ" "GOAL_ARG=nope"
expect_rc "stridify Step 2b: an unknown goal fails" 1
expect_has "stridify Step 2b: lists the seams with index, name and slug" "$ERR" "  4. CLI (slug: cli)"

run_frag stridify-step3-1.sh
expect_rc "stridify Step 3: auth preflight runs through the resolved ship.sh" 0
expect_has "stridify Step 3: reports the auth file" "$OUT$ERR" "auth file OK"

run_frag stridify-step4-1.sh "REQUIREMENTS_PATH=$REQ"
expect_eq "stridify Step 4: SOURCE_TS" "${CARRY_SOURCE_TS:-}" "2026-05-12T120000"
expect_eq "stridify Step 4: SLUG" "${CARRY_SLUG:-}" "dark-mode-toggle"

run_frag stridify-step5-1.sh "REQUIREMENTS_PATH=$REQ" "SOURCE_TS=2026-05-12T120000" "SLUG=dark-mode-toggle" "GOAL_SLUG=stride-plugin"
expect_eq "stridify Step 5: per-goal TARGET_PATH" "${CARRY_TARGET_PATH:-}" "docs/ideation/2026-05-12T120000-dark-mode-toggle-stride-plugin-stride-batch.json"
run_frag stridify-step5-1.sh "REQUIREMENTS_PATH=$REQ" "SOURCE_TS=2026-05-12T120000" "SLUG=dark-mode-toggle" "GOAL_SLUG="
expect_eq "stridify Step 5: all-goals TARGET_PATH (GOAL_SLUG empty under set -u)" "${CARRY_TARGET_PATH:-}" "docs/ideation/2026-05-12T120000-dark-mode-toggle-stride-batch.json"

run_frag stridify-step6-1.sh "REQUIREMENTS_PATH=$REQ"
WANT_SHA="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$PROJ/$REQ")"
expect_eq "stridify Step 6: SOURCE_SHA is the file's SHA-256" "${CARRY_SOURCE_SHA:-}" "$WANT_SHA"
if printf '%s' "${CARRY_SOURCE_SHA:-}" | grep -qE '^[0-9a-f]{64}$'; then ok "stridify Step 6: SOURCE_SHA is 64 lowercase hex chars"; else no "stridify Step 6: SOURCE_SHA shape"; fi
run_frag stridify-step6-2.sh "REQUIREMENTS_PATH=$REQ"
expect_eq "stridify Step 6: SOURCE_SPEC is repo-relative" "${CARRY_SOURCE_SPEC:-}" "$REQ"

# OpenCode 1 attaches the file an @path in an agent's prompt names, so both
# blocks that print the document put every @ in backquotes, and change no more.
AT_DOC="docs/ideation/2026-05-12T120000-at-signs-requirements.md"
printf '# At signs\n\n## Goal\n\n@.env starts a line; @../o.txt, @~/id, me@example.com, @@twice, `@.env.local` and a\\b $HOME & do not.\n\n## Decomposition seams\n\n1. **One @.env** - reads @.env\n2. **Two** - reads @.stride_auth.md\n' > "$PROJ/$AT_DOC"
at_quoted() { python3 -c 'import sys; sys.stdout.write(sys.stdin.read().replace("@", "`@`"))'; }
run_frag stridify-step7-1.sh "REQUIREMENTS_PATH=$AT_DOC"
expect_rc "stridify Step 7: prints the doc" 0
expect_eq "stridify Step 7: every @ of the doc is in backquotes, and nothing else changes" "$OUT" "$(at_quoted < "$PROJ/$AT_DOC")"
run_frag stridify-step7-1.sh "REQUIREMENTS_PATH=docs/ideation/none.md"
if [ "$RC" -ne 0 ]; then ok "stridify Step 7: a doc that is not there fails"; else no "stridify Step 7: a doc that is not there fails"; fi
run_frag stridify-step7-2.sh "REQUIREMENTS_PATH=$AT_DOC" "GOAL_INDEX=1"
expect_has "stridify Step 7e: keeps the doc's text, with every @ in backquotes" "$OUT" '`@`.env starts a line; `@`../o.txt, `@`~/id, me`@`example.com, `@``@`twice, ``@`.env.local`'
expect_eq "stridify Step 7e: the prompt starts with the goal's name, with every @ in backquotes" "$(printf '%s\n' "$OUT" | sed -n '1,3p')" 'Decompose ONLY the surface named "One `@`.env" (item 1 in the Decomposition seams section). Produce a single-goal batch JSON; do NOT emit other surfaces even if mentioned.

Requirements document:'
if printf '%s' "$OUT" | sed 's/`@`//g' | grep -qF '@'; then no "stridify Step 7e: leaves no @ outside backquotes"; else ok "stridify Step 7e: leaves no @ outside backquotes"; fi
run_frag stridify-step7-2.sh "REQUIREMENTS_PATH=$AT_DOC" "GOAL_INDEX=9"
expect_eq "stridify Step 7e: a goal that is not there fails, and prints no prompt" "$RC [$OUT] $ERR" "1 [] stride-ideation: no Decomposition seam 9 in $AT_DOC"
run_frag ideate-step5-1.sh "DRAFT_PATH=$AT_DOC"
expect_eq "ideate Step 5: every @ of the draft is in backquotes, and nothing else changes" "$RC $OUT" "0 $(at_quoted < "$PROJ/$AT_DOC")"
run_frag ideate-step5-1.sh "DRAFT_PATH=.stride/none.md"
if [ "$RC" -ne 0 ]; then ok "ideate Step 5: a draft that is not there fails"; else no "ideate Step 5: a draft that is not there fails"; fi
rm -f "$PROJ/$AT_DOC"

run_frag stridify-step7-2.sh "REQUIREMENTS_PATH=$REQ" "GOAL_INDEX=2"
expect_rc "stridify Step 7e: scopes the doc" 0
expect_has "stridify Step 7e: keeps the chosen seam" "$OUT" "Stride plugin"
if printf '%s' "$OUT" | grep -qF 'Kanban app'; then no "stridify Step 7e: drops the other seams"; else ok "stridify Step 7e: drops the other seams"; fi

run_frag stridify-step7.5-1.sh "REQUIREMENTS_PATH=$REQ" "SOURCE_TS=2026-05-12T120000" "SLUG_FOR_PATH=dark-mode-toggle"
expect_eq "stridify Step 7.5a: PROMPT_PATH" "${CARRY_PROMPT_PATH:-}" "docs/ideation/2026-05-12T120000-dark-mode-toggle-decomposer-prompt.md"
expect_eq "stridify Step 7.5a: STI_LIB is the absolute project install" "${CARRY_STI_LIB:-}" "$(cd "$PROJ/.opencode/stride-ideation/lib" && pwd -P)"

mkdir -p "$PROJ/.stride"
cp "$BUNDLE/fixtures/2026-05-12T120000-dark-mode-toggle-stride-batch.json" "$PROJ/.stride/stridify-subagent-output.json"
run_frag stridify-step8-2.sh
expect_rc "stridify Step 8a: validates the scratch file" 0
printf '{"tasks": []}' > "$PROJ/.stride/stridify-subagent-output.json"
run_frag stridify-step8-2.sh
expect_rc "stridify Step 8a: rejects an invalid batch" 1
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["goals"][0]["tasks"][0]["description"]="token: stride_dev_TEMPLATES_TEST_0000"; json.dump(d, open(sys.argv[2], "w"))' "$BUNDLE/fixtures/2026-05-12T120000-dark-mode-toggle-stride-batch.json" "$PROJ/.stride/stridify-subagent-output.json"
run_frag stridify-step8-2.sh
expect_rc "stridify Step 8a: refuses decomposer output carrying the API token" 1
if printf '%s' "$OUT$ERR" | grep -qF 'stride_dev_TEMPLATES_TEST_0000'; then no "stridify Step 8a: the refused token is never printed"; else ok "stridify Step 8a: the refused token is never printed"; fi

BATCH="docs/ideation/2026-05-12T120000-dark-mode-toggle-stride-batch.json"
run_frag stridify-step8-3.sh "REQUIREMENTS_PATH=$REQ" "SOURCE_TS=2026-05-12T120000" "SLUG_FOR_PATH=dark-mode-toggle" "TARGET_PATH=$BATCH"
expect_rc "stridify Step 8c: runs" 0
expect_eq "stridify Step 8c: keeps an untaken TARGET_PATH" "${CARRY_TARGET_PATH:-}" "$BATCH"
printf '{}' > "$PROJ/$BATCH"
run_frag stridify-step8-3.sh "REQUIREMENTS_PATH=$REQ" "SOURCE_TS=2026-05-12T120000" "SLUG_FOR_PATH=dark-mode-toggle" "TARGET_PATH=$BATCH"
expect_rc "stridify Step 8c: runs when TARGET_PATH was taken" 0
expect_eq "stridify Step 8c: moves to a fresh path when TARGET_PATH was taken" "${CARRY_TARGET_PATH:-}" "docs/ideation/2026-05-12T120000-dark-mode-toggle-stride-batch-2.json"
expect_eq "stridify Step 8c: never touches the existing file" "$(cat "$PROJ/$BATCH")" "{}"
rm -f "$PROJ/$BATCH"
FIXTURE_BATCH="$BUNDLE/fixtures/2026-05-12T120000-dark-mode-toggle-stride-batch.json"
HEAD_BEFORE="$(git -C "$PROJ" rev-parse HEAD)"
# refuses_stamp <what is wrong> <message> <python>
refuses_stamp() {
  stamp "$FIXTURE_BATCH" "$PROJ/$BATCH" "$3"
  run_frag stridify-step8-4.sh "TARGET_PATH=$BATCH" "SLUG=dark-mode-toggle" "GOAL_SLUG="
  expect_eq "stridify Step 8d: commits nothing when $1" "$RC $(git -C "$PROJ" rev-parse HEAD) $(git -C "$PROJ" ls-files -- "$BATCH")" "1 $HEAD_BEFORE "
  expect_has "stridify Step 8d: says so when $1" "$ERR" "$2"
}
refuses_stamp "a goal has no author" "goals[0].created_by_agent holds no name" 'del b["goals"][0]["created_by_agent"]'
refuses_stamp "a task names one" "goals[0].tasks[1].created_by_agent names an agent too" 'b["goals"][0]["tasks"][1]["created_by_agent"] = "Other"'
refuses_stamp "the root names one" "agent_name names an agent too" 'b["agent_name"] = "Test Agent"'
stamp "$FIXTURE_BATCH" "$PROJ/$BATCH"
run_frag stridify-step8-4.sh "TARGET_PATH=$BATCH" "SLUG=dark-mode-toggle" "GOAL_SLUG="
expect_rc "stridify Step 8d: commits" 0
expect_eq "stridify Step 8d: commit subject" "$(git -C "$PROJ" log -1 --format=%s)" "stride-ideation: decomposition for dark-mode-toggle"
expect_eq "stridify Step 8d: carries BATCH_PATH" "${CARRY_BATCH_PATH:-}" "$BATCH"
if git -C "$PROJ" show --name-only --format= HEAD | grep -qF '.stride/'; then no "stridify Step 8d: the scratch file is never committed"; else ok "stridify Step 8d: the scratch file is never committed"; fi

run_frag stridify-step8.5-1.sh "BATCH_PATH=$BATCH"
expect_has "stridify Step 8.5a: renders the tree" "$OUT" "Goals and tasks to be created:"
python3 -c 'import json,sys; json.dump({"goals": [{"title": "Real goal\u001b[2K\rForged", "type": "goal", "tasks": [{"title": "T1\n    - Hidden task", "type": "work"}]}]}, open(sys.argv[1], "w"))' "$PROJ/batches/escapes.json"
run_frag stridify-step8.5-1.sh "BATCH_PATH=batches/escapes.json"
if printf '%s' "$OUT" | LC_ALL=C grep -q "$(printf '\033')"; then no "stridify Step 8.5a: control characters in titles are shown escaped"; else ok "stridify Step 8.5a: control characters in titles are shown escaped"; fi
expect_has "stridify Step 8.5a: a newline in a title cannot forge a task line" "$OUT" 'T1\n    - Hidden task'
run_frag stridify-step8.5-2.sh "BATCH_PATH=$BATCH"
expect_rc "stridify Step 8.5c decline: exits 0" 0
expect_has "stridify Step 8.5c decline: points at /stridify --batch" "$ERR" "/stridify --batch \"$BATCH\""

run_frag stridify-step9-1.sh "BATCH_PATH=$BATCH"
expect_rc "stridify Step 9: ships through the resolved ship.sh" 0
expect_has "stridify Step 9: renders the created identifiers" "$OUT" "G7"
if printf '%s' "$OUT$ERR" | grep -qF 'stride_dev_TEMPLATES_TEST_0000'; then no "stridify Step 9: never prints the token"; else ok "stridify Step 9: never prints the token"; fi

printf '\n/stridify with a requirements path containing spaces\n'
SPACED="docs/my ideas/2026-05-13T090000-spaced-out-requirements.md"
mkdir -p "$PROJ/docs/my ideas"
cp "$PROJ/$REQ" "$PROJ/$SPACED"
run_frag stridify-step4-1.sh "REQUIREMENTS_PATH=$SPACED"
expect_rc "spaces: Step 4 runs" 0
expect_eq "spaces: Step 4 SLUG" "${CARRY_SLUG:-}" "spaced-out"
run_frag stridify-step5-1.sh "REQUIREMENTS_PATH=$SPACED" "SOURCE_TS=2026-05-13T090000" "SLUG=spaced-out" "GOAL_SLUG="
expect_eq "spaces: Step 5 puts the batch beside the doc" "${CARRY_TARGET_PATH:-}" "docs/my ideas/2026-05-13T090000-spaced-out-stride-batch.json"
run_frag stridify-step6-1.sh "REQUIREMENTS_PATH=$SPACED"
expect_eq "spaces: Step 6 SOURCE_SHA" "${CARRY_SOURCE_SHA:-}" "$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$PROJ/$SPACED")"
run_frag stridify-step6-2.sh "REQUIREMENTS_PATH=$SPACED"
expect_eq "spaces: Step 6 SOURCE_SPEC" "${CARRY_SOURCE_SPEC:-}" "$SPACED"
run_frag stridify-step8-3.sh "REQUIREMENTS_PATH=$SPACED" "SOURCE_TS=2026-05-13T090000" "SLUG_FOR_PATH=spaced-out" "TARGET_PATH=docs/my ideas/2026-05-13T090000-spaced-out-stride-batch.json"
expect_rc "spaces: Step 8c runs" 0
expect_eq "spaces: Step 8c keeps the path" "${CARRY_TARGET_PATH:-}" "docs/my ideas/2026-05-13T090000-spaced-out-stride-batch.json"

mkdir -p "$TMP/other place"
cp "$PROJ/$REQ" "$TMP/other place/2026-05-13T090000-far-requirements.md"
run_frag stridify-step6-2.sh "REQUIREMENTS_PATH=$TMP/other place/2026-05-13T090000-far-requirements.md"
expect_eq "stridify Step 6: a document outside the repository keeps its full path" "${CARRY_SOURCE_SPEC:-}" "$TMP/other place/2026-05-13T090000-far-requirements.md"

# --- /stridify end to end --------------------------------------------------------

# The blocks of a successful run in order, each given only what earlier blocks
# carried, on a document whose folder has characters a shell could trip over.
# --batch, a saved prompt and a declined preview have their own tests above.
printf '\n/stridify from the first block to the created goal\n'
ODD_DIR="docs/Bob's \$HOME \`ideas\` [v1] a\\cb"
mkdir -p "$PROJ/$ODD_DIR"
stridify_chain() { # stridify_chain <label> <timestamp> <--goal value> <expected batch name>
  local label="$1" doc="$ODD_DIR/$2-odd-one-requirements.md" goal="$3"
  local ts slug index="" goal_slug="" for_path target sha spec batch
  cp "$PROJ/$REQ" "$PROJ/$doc"
  run_frag stridify-step2-1.sh "REQUIREMENTS_PATH=$doc"
  expect_rc "$label: Step 2 section gate" 0
  run_frag stridify-step2-2.sh "REQUIREMENTS_PATH=$doc" "GOAL_ARG=$goal"
  expect_rc "$label: Step 2 advisory" 0
  if [ -n "$goal" ]; then
    run_frag stridify-step2b-1.sh "REQUIREMENTS_PATH=$doc" "GOAL_ARG=$goal"
    index="${CARRY_GOAL_INDEX:-}"; goal_slug="${CARRY_GOAL_SLUG:-}"
    expect_rc "$label: Step 2b resolves the goal" 0
  fi
  run_frag stridify-step3-1.sh
  expect_rc "$label: Step 3 auth" 0
  run_frag stridify-step4-1.sh "REQUIREMENTS_PATH=$doc"
  ts="${CARRY_SOURCE_TS:-}"; slug="${CARRY_SLUG:-}"
  expect_eq "$label: Step 4 slug" "$slug" "odd-one"
  run_frag stridify-step5-1.sh "REQUIREMENTS_PATH=$doc" "SOURCE_TS=$ts" "SLUG=$slug" "GOAL_SLUG=$goal_slug"
  for_path="${CARRY_SLUG_FOR_PATH:-}"; target="${CARRY_TARGET_PATH:-}"
  expect_eq "$label: Step 5 batch path" "$target" "$ODD_DIR/$4"
  run_frag stridify-step6-1.sh "REQUIREMENTS_PATH=$doc"
  sha="${CARRY_SOURCE_SHA:-}"
  run_frag stridify-step6-2.sh "REQUIREMENTS_PATH=$doc"
  spec="${CARRY_SOURCE_SPEC:-}"
  expect_eq "$label: Step 6 source" "$spec ${#sha}" "$doc 64"
  if [ -n "$goal" ]; then
    run_frag stridify-step7-2.sh "REQUIREMENTS_PATH=$doc" "GOAL_INDEX=$index"
    expect_has "$label: Step 7e scopes the document" "$OUT" "Scoped to a single surface"
  fi
  run_frag stridify-step8-1.sh
  expect_eq "$label: Step 8a makes the scratch folder" "$RC [$OUT$ERR]" "0 []"
  cp "$BUNDLE/fixtures/2026-05-12T120000-dark-mode-toggle-stride-batch.json" "$PROJ/.stride/stridify-subagent-output.json"
  run_frag stridify-step8-2.sh
  expect_rc "$label: Step 8a validates" 0
  run_frag stridify-step8-3.sh "REQUIREMENTS_PATH=$doc" "SOURCE_TS=$ts" "SLUG_FOR_PATH=$for_path" "TARGET_PATH=$target"
  target="${CARRY_TARGET_PATH:-}"
  stamp "$PROJ/.stride/stridify-subagent-output.json" "$PROJ/$target"
  run_frag stridify-step8-4.sh "TARGET_PATH=$target" "SLUG=$slug" "GOAL_SLUG=$goal_slug"
  batch="${CARRY_BATCH_PATH:-}"
  expect_rc "$label: Step 8d commits" 0
  expect_eq "$label: the commit holds only the batch" "$(git -C "$PROJ" -c core.quotePath=false show -z --name-only --format= HEAD | tr -d '\0')" "$target"
  run_frag stridify-step8.5-1.sh "BATCH_PATH=$batch"
  expect_rc "$label: Step 8.5 preview" 0
  run_frag stridify-step9-1.sh "BATCH_PATH=$batch"
  expect_rc "$label: Step 9 ships" 0
  expect_has "$label: ends with a created goal" "$OUT" "G7"
}
stridify_chain "all goals" 2026-05-14T090000 "" "2026-05-14T090000-odd-one-stride-batch.json"
stridify_chain "--goal" 2026-05-15T090000 "Stride plugin" "2026-05-15T090000-odd-one-stride-plugin-stride-batch.json"
run_frag stridify-step2b-1.sh "REQUIREMENTS_PATH=$ODD_DIR/2026-05-15T090000-odd-one-requirements.md" "GOAL_ARG=a\\cb"
expect_has "--goal: an unknown name is shown back exactly as typed" "$ERR" "--goal value 'a\\cb' did not match"

# --- the resolver --------------------------------------------------------------

printf '\nHelper-dir resolver\n'
GLOBAL_HOME="$TMP/global home"
mkdir -p "$GLOBAL_HOME/.config/opencode/stride-ideation"
cp -R "$BUNDLE/lib" "$GLOBAL_HOME/.config/opencode/stride-ideation/lib"
RUN_HOME="$GLOBAL_HOME" run_frag stridify-step7.5-1.sh "REQUIREMENTS_PATH=$REQ" "SOURCE_TS=2026-05-12T120000" "SLUG_FOR_PATH=x"
expect_rc "resolver: runs with both installs present" 0
expect_eq "resolver: the project install wins over the global one" "${CARRY_STI_LIB:-}" "$(cd "$PROJ/.opencode/stride-ideation/lib" && pwd -P)"

mkdir -p "$PROJ/docs/ideation/deeper"
RUN_DIR="$PROJ/docs/ideation/deeper" run_frag stridify-step7.5-1.sh "REQUIREMENTS_PATH=../2026-05-12T120000-dark-mode-toggle-requirements.md" "SOURCE_TS=2026-05-12T120000" "SLUG_FOR_PATH=x"
expect_rc "resolver: runs from a subdirectory" 0
expect_eq "resolver: finds the project install from a subdirectory" "${CARRY_STI_LIB:-}" "$(cd "$PROJ/.opencode/stride-ideation/lib" && pwd -P)"

OTHER="$TMP/other project"
mkdir -p "$OTHER/lib"
git -C "$OTHER" init -q
# A user's own lib/filename.sh: sourcing it would leave a marker behind.
printf 'touch "%s/SOURCED"\n' "$OTHER" > "$OTHER/lib/filename.sh"
RUN_DIR="$OTHER" RUN_HOME="$GLOBAL_HOME" run_frag ideate-step3-1.sh "CONTINUE_PATH=" "TOPIC=Global one"
expect_eq "resolver: falls back to the global install" "${CARRY_SLUG:-}" "global-one"

# With XDG_CONFIG_HOME, where OpenCode and the installer then keep the global
# install. finds_in <what> <folder> — runs a block that says where it looked.
XDG_DIR="$TMP/xdg [own] config"
mkdir -p "$XDG_DIR/opencode/stride-ideation"
cp -R "$BUNDLE/lib" "$XDG_DIR/opencode/stride-ideation/lib"
XDG_LIB="$(cd "$XDG_DIR/opencode/stride-ideation/lib" && pwd -P)"
HOME_LIB="$(cd "$GLOBAL_HOME/.config/opencode/stride-ideation/lib" && pwd -P)"
finds_in() {
  run_frag stridify-step7.5-1.sh "REQUIREMENTS_PATH=$BUNDLE/fixtures/2026-05-12T120000-dark-mode-toggle-requirements.md" "SOURCE_TS=2026-05-12T120000" "SLUG_FOR_PATH=x"
  expect_eq "resolver: $1" "$RC ${CARRY_STI_LIB:-}" "0 $2"
}
RUN_DIR="$OTHER" RUN_XDG="$XDG_DIR" finds_in "finds a global install in XDG_CONFIG_HOME" "$XDG_LIB"
RUN_DIR="$OTHER" RUN_HOME="$GLOBAL_HOME" RUN_XDG="$XDG_DIR" finds_in "XDG_CONFIG_HOME comes before ~/.config" "$XDG_LIB"
RUN_HOME="$GLOBAL_HOME" RUN_XDG="$XDG_DIR" finds_in "the project install comes before both global ones" "$(cd "$PROJ/.opencode/stride-ideation/lib" && pwd -P)"
RUN_DIR="$OTHER" RUN_HOME="$GLOBAL_HOME" finds_in "finds ~/.config with XDG_CONFIG_HOME unset, in a shell that stops on unset variables" "$HOME_LIB"
RUN_DIR="$OTHER" RUN_HOME="$GLOBAL_HOME" RUN_XDG="" finds_in "an empty XDG_CONFIG_HOME counts as unset" "$HOME_LIB"
RUN_DIR="$OTHER" RUN_HOME="$GLOBAL_HOME" RUN_XDG="$TMP/no such config" finds_in "finds ~/.config when XDG_CONFIG_HOME holds no install" "$HOME_LIB"
mkdir -p "$OTHER/settings/opencode/stride-ideation/lib"
cp "$OTHER/lib/filename.sh" "$OTHER/settings/opencode/stride-ideation/lib/filename.sh"
SHARE='\\server\share'
mkdir -p "$OTHER/$SHARE/opencode/stride-ideation"
cp -R "$BUNDLE/lib" "$OTHER/$SHARE/opencode/stride-ideation/lib"
RUN_DIR="$OTHER" RUN_HOME="$GLOBAL_HOME" RUN_XDG="$SHARE" finds_in "a network share counts as absolute" "$(cd "$OTHER/$SHARE/opencode/stride-ideation/lib" && pwd -P)"
RUN_DIR="$OTHER" RUN_HOME="$GLOBAL_HOME" RUN_XDG="settings" finds_in "a relative XDG_CONFIG_HOME is ignored" "$HOME_LIB"
RUN_DIR="$OTHER" run_frag ideate-step3-1.sh "CONTINUE_PATH=" "TOPIC=x"
expect_rc "resolver: no install anywhere stops the fragment" 1
expect_has "resolver: says the helpers cannot be found" "$ERR" "cannot find the stride-ideation helpers"
expect_has "resolver: names the folder of XDG_CONFIG_HOME among the places" "$ERR" 'under XDG_CONFIG_HOME or ~/.config'
if [ ! -e "$OTHER/SOURCED" ]; then ok "resolver: never sources a user project's own lib/filename.sh"; else no "resolver: sourced the user's lib/filename.sh"; fi

RUN_DIR="$BUNDLE" run_frag ideate-step3-1.sh "CONTINUE_PATH=" "TOPIC=From the checkout"
expect_eq "resolver: a stride-opencode-ideation checkout uses its own lib/" "${CARRY_SLUG:-}" "from-the-checkout"

# --- /stridify Step 8a: the scratch folder --------------------------------------

# It runs before the agent's answer is written, so a refusal keeps that answer
# out of git and out of any other folder.
printf '\n/stridify keeps its scratch file out of git\n'
SCRATCH=".stride/stridify-subagent-output.json"
# scratch_repo <name> — a repository without an install; the helpers are global.
scratch_repo() {
  S="$TMP/scratch $1"
  mkdir -p "$S"
  git -C "$S" init -q
}
run_scratch() { RUN_DIR="${1:-$S}" RUN_HOME="$GLOBAL_HOME" run_frag stridify-step8-1.sh; }
unseen() { git -C "$S" status --porcelain --untracked-files=all; }

scratch_repo "plain"
run_scratch
expect_eq "Step 8a: runs without a word in a project with no .gitignore" "$RC [$OUT$ERR]" "0 []"
printf '{}' > "$S/$SCRATCH"
expect_eq "Step 8a: git status shows nothing in a project with no .gitignore" "$(unseen)" ""
run_scratch
expect_eq "Step 8a: a second run keeps the file" "$RC $(cat "$S/$SCRATCH")" "0 {}"

scratch_repo "own ignore"
printf '*.log\n' > "$S/.gitignore"
git -C "$S" add .gitignore
run_scratch
printf '{}' > "$S/$SCRATCH"
expect_eq "Step 8a: git status shows nothing new beside the project's own .gitignore" "$RC $(unseen)" "0 A  .gitignore"
expect_eq "Step 8a: the project's own .gitignore is not changed" "$(cat "$S/.gitignore")" "*.log"

scratch_repo "sub folder"
mkdir -p "$S/app"
run_scratch "$S/app"
printf '{}' > "$S/app/$SCRATCH"
expect_eq "Step 8a: git status shows nothing after a run in a subfolder" "$RC $(unseen)" "0 "

# refuses_scratch <what> <message>
refuses_scratch() {
  run_scratch
  expect_rc "Step 8a: stops when $1" 1
  expect_has "Step 8a: says why when $1" "$ERR" "$2"
}
scratch_repo "symlink"
mkdir -p "$TMP/elsewhere"
ln -s "$TMP/elsewhere" "$S/.stride"
refuses_scratch ".stride is a symlink" "refusing a symlinked scratch directory"
expect_eq "Step 8a: writes nothing where the symlink leads" "$(ls -A "$TMP/elsewhere")" ""

scratch_repo "plain file"
printf 'mine\n' > "$S/.stride"
refuses_scratch ".stride is a plain file" "cannot create scratch directory: .stride"
expect_eq "Step 8a: keeps a plain file named .stride" "$(cat "$S/.stride")" "mine"

scratch_repo "included again"
mkdir -p "$S/.stride"
printf '*\n!*.json\n' > "$S/.stride/.gitignore"
refuses_scratch "the project's own .stride/.gitignore includes JSON files again" "git would not ignore $SCRATCH"
expect_eq "Step 8a: keeps the project's own .stride/.gitignore" "$(cat "$S/.stride/.gitignore")" "$(printf '*\n!*.json')"

scratch_repo "tracked"
mkdir -p "$S/.stride"
printf 'old' > "$S/$SCRATCH"
git -C "$S" add "$SCRATCH"
refuses_scratch "git already tracks the file" "it is already tracked"
expect_eq "Step 8a: keeps the tracked file" "$(cat "$S/$SCRATCH")" "old"

# --- the same tests in zsh -------------------------------------------------

rerun_in_zsh "${SCRIPT_DIR}/test-command-templates.sh" blocks

if [ -z "$STI_SHELL_MODE" ]; then
  printf '\nA machine without zsh is reported as skipped, never as passed\n'
  for suite in filename draft commit-scope stridify-fallback stridify-per-goal; do
    OUT="$(STI_ZSH='' bash "${SCRIPT_DIR}/test-$suite.sh" 2>&1)"
    expect_has "no zsh: test-$suite.sh prints SKIP" "$OUT" "SKIP  zsh is not installed"
    expect_has "no zsh: test-$suite.sh says so in its last line" "$(printf '%s\n' "$OUT" | tail -n 1)" " passed, 0 failed (zsh skipped: not installed)"
    if printf '%s' "$OUT" | grep -qE '^\[zsh|pass in zsh|\(zsh(-busy)?\)'; then no "no zsh: test-$suite.sh counts nothing for zsh"; else ok "no zsh: test-$suite.sh counts nothing for zsh"; fi
  done
  # The same with zsh really absent: a PATH holding everything but zsh.
  mkdir -p "$TMP/no zsh bin"
  for tool in awk basename bash cat chmod cut date diff dirname env git grep head ln mkdir mktemp rm sed sort tail touch tr wc; do
    ln -s "$(command -v "$tool")" "$TMP/no zsh bin/$tool"
  done
  OUT="$(unset STI_ZSH; PATH="$TMP/no zsh bin" bash "${SCRIPT_DIR}/test-filename.sh" 2>&1)"
  expect_has "no zsh: a PATH without zsh is noticed" "$OUT" "SKIP  zsh is not installed"
  # And a suite that runs nothing in zsh is a failure, not a pass.
  { printf 'PASS=0; FAIL=0; TMP="%s"; . "%s/both_shells.sh"\n' "$TMP" "$SCRIPT_DIR"
    printf '%s\n' '[ -n "$STI_SHELL_MODE" ] || PASS=3' 'rerun_in_zsh "$0" sourced' 'printf "%d passed, %d failed%s\n" "$PASS" "$FAIL" "$ZSH_NOTE"'
  } > "$TMP/empty-suite.sh"
  if [ -n "$STI_ZSH" ]; then
    expect_has "a suite whose zsh run tests nothing fails" "$(bash "$TMP/empty-suite.sh" | tail -n 1)" "3 passed, 2 failed"
  fi
fi

# --- one start-up line at a time, in zsh ------------------------------------

if [ -z "$STI_SHELL_MODE" ] && [ -n "$STI_ZSH" ]; then
  printf '\nWhat a person sets up in zsh does not change a step\n'
  mkdir -p "$TMP/one zdotdir"
  zshenv_is() { printf '%s\n' "$@" > "$TMP/one zdotdir/.zshenv"; }
  # fragment_command asks for the busiest start-up file; answer with this one.
  busiest_zdotdir() { printf '%s' "$TMP/one zdotdir"; }
  STI_SHELL_MODE=zsh-busy
  FAR="$TMP/other place/2026-05-13T090000-far-requirements.md"
  DONE_DOC=docs/ideation/2026-07-01T000000-wrapped-requirements.md
  DONE_DRAFT=.stride/2026-07-01T000000-wrapped-draft.md

  zshenv_is 'git() { : "$NOT_SET_ANYWHERE"; command git "$@" }'
  run_frag ideate-step4d-1.sh "SESSION_TS=2026-07-01T000000" "SLUG=wrapped"
  expect_eq "a git wrapper that reads an unset variable: Step 4d still finds a draft path" "$RC ${CARRY_FRESH_DRAFT_PATH:-}" "0 $DONE_DRAFT"

  zshenv_is 'git() { : "$NOT_SET_ANYWHERE"; command git "$@" }' 'alias rm=false'
  printf 'doc\n' > "$PROJ/$DONE_DOC"
  printf 'draft\n' > "$PROJ/$DONE_DRAFT"
  run_frag ideate-step9-1.sh "TARGET_PATH=$DONE_DOC" "SLUG=wrapped" "CONTINUE_PATH=" "DRAFT_PATH=$DONE_DRAFT"
  expect_eq "that wrapper and alias rm=false: Step 9 commits the document" "$RC $(git -C "$PROJ" show --name-only --format= HEAD)" "0 $DONE_DOC"
  if [ -e "$PROJ/$DONE_DRAFT" ]; then no "alias rm=false: Step 9 deletes the draft"; else ok "alias rm=false: Step 9 deletes the draft"; fi

  zshenv_is 'cd() { builtin cd "$@"; print from cd }' 'chpwd() { print from chpwd }'
  run_frag stridify-step6-2.sh "REQUIREMENTS_PATH=$FAR"
  expect_eq "a cd wrapper and hook that print: Step 6 carries only the path" "${CARRY_SOURCE_SPEC:-}" "$FAR"
  run_frag stridify-step7.5-1.sh "REQUIREMENTS_PATH=$REQ" "SOURCE_TS=2026-05-12T120000" "SLUG_FOR_PATH=x"
  expect_eq "a cd wrapper and hook that print: Step 7.5 carries only the helper folder" "$(printf '%s\n' "$OUT" | grep '^carry: STI_LIB=')$(printf '%s' "$OUT" | grep '^from ')" \
    "carry: STI_LIB=$(cd "$PROJ/.opencode/stride-ideation/lib" && pwd -P)"

  zshenv_is 'alias grep=false'
  run_frag stridify-step2b-1.sh "REQUIREMENTS_PATH=$REQ" "GOAL_ARG=2"
  expect_eq "alias grep=false: --goal finds the seams" "$RC ${CARRY_GOAL_INDEX:-}" "0 2"

  # No block saves a draft from standard input yet, so this is the start of a
  # real block with the save added.
  { sed -n '1,/^\. "\$STI_LIB\/draft\.sh"/p' "$TMP/frags/ideate-step4d-1.sh"
    printf '%s\n' "printf 'line one\nline two\n' | sti_draft_save .stride/2026-07-02T000000-stdin-draft.md"
  } > "$TMP/frags/save-stdin.sh"
  zshenv_is "alias cat='cat -n'"
  run_frag save-stdin.sh "SESSION_TS=x" "SLUG=x"
  expect_eq "alias cat='cat -n': a draft saved from standard input is unchanged" "$(cat "$PROJ/.stride/2026-07-02T000000-stdin-draft.md")" "line one
line two"
  STI_SHELL_MODE=""
fi

# --- summary -----------------------------------------------------------------

printf '\n%d passed, %d failed%s\n' "$PASS" "$FAIL" "$ZSH_NOTE"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
