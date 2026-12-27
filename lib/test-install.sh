#!/usr/bin/env bash
# Tests for install.sh — source detection (local checkout vs. piped stdin vs.
# a user's project that merely looks like a bundle), the bundle-owned
# stride-ideation/ helper layout and what it leaves out, older installs, global
# mode with and without XDG_CONFIG_HOME, and the AGENTS.md managed block. A PowerShell mirror lives at lib/test-install.ps1.
#
# No network: `git` is replaced by a PATH-prepended fake that counts its
# calls and "clones" by copying this checkout's bundle files into the target.
# HOME is always a scratch directory, and XDG_CONFIG_HOME is unset unless a
# case names one in RUN_XDG, so nothing is written to the real folders.
#
# Run:
#   ./lib/test-install.sh
#
# Exits 0 if all tests pass, non-zero otherwise.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUNDLE="$(cd "${SCRIPT_DIR}/.." && pwd)"
INSTALL="${BUNDLE}/install.sh"

PASS=0
FAIL=0
ROOT=""

cleanup() {
  if [ -n "$ROOT" ] && [ -d "$ROOT" ]; then
    rm -rf "$ROOT"
  fi
}
trap cleanup EXIT

# A space in every scratch path, so an unquoted expansion anywhere fails.
ROOT="$(mktemp -d)"
TMP="$ROOT/install tests"
mkdir -p "$TMP"

ok() { PASS=$(( PASS + 1 )); printf 'PASS  %s\n' "$1"; }
no() { FAIL=$(( FAIL + 1 )); printf 'FAIL  %s\n' "$1"; if [ -n "${2:-}" ]; then printf '      %s\n' "$2"; fi; }

check() { # check <label> <command...> — passes when the command succeeds
  local label="$1"; shift
  if "$@"; then ok "$label"; else no "$label"; fi
}

# --- fake git ---------------------------------------------------------------

mkdir -p "$TMP/bin"
cat > "$TMP/bin/git" <<'EOF'
#!/usr/bin/env bash
# Fake git for lib/test-install.sh: records the call, then "clones" by copying
# $FAKE_GIT_SRC's bundle files into the last argument.
echo "$*" >> "$FAKE_GIT_LOG"
[ "${1:-}" = "clone" ] || exit 0
for dest in "$@"; do :; done
printf '%s\n' "$dest" >> "$FAKE_GIT_LOG.dest"
mkdir -p "$dest"
for e in AGENTS.md README.md install.sh install.ps1 commands skills agents lib fixtures; do
  if [ -e "$FAKE_GIT_SRC/$e" ]; then cp -R "$FAKE_GIT_SRC/$e" "$dest/"; fi
done
EOF
chmod +x "$TMP/bin/git"

# run_install <case> <mode: local|piped> [args...] — runs install.sh in
# $TMP/<case>/project with the fake git. Leaves $P (project), $H (home),
# $C/out, $C/err, $C/rc and $C/git.log. $RUN_XDG, when set (also to an empty
# value), is the installer's XDG_CONFIG_HOME.
run_install() {
  local name="$1" how="$2"; shift 2
  local xdg=(env -u XDG_CONFIG_HOME)
  if [ -n "${RUN_XDG+set}" ]; then xdg=(env "XDG_CONFIG_HOME=$RUN_XDG"); fi
  C="$TMP/$name"; P="$C/project"; H="$C/home"
  mkdir -p "$P" "$H"
  : > "$C/git.log"
  if [ "$how" = "piped" ]; then
    (cd "$P" && PATH="$TMP/bin:$PATH" HOME="$H" FAKE_GIT_LOG="$C/git.log" \
      FAKE_GIT_SRC="${FAKE_SRC:-$BUNDLE}" "${xdg[@]}" bash -s -- "$@" < "$INSTALL" > "$C/out" 2> "$C/err")
  else
    (cd "$P" && PATH="$TMP/bin:$PATH" HOME="$H" FAKE_GIT_LOG="$C/git.log" \
      FAKE_GIT_SRC="${FAKE_SRC:-$BUNDLE}" "${xdg[@]}" bash "$INSTALL" "$@" > "$C/out" 2> "$C/err")
  fi
  echo "$?" > "$C/rc"
}

rc_is() {
  local got; got="$(cat "$C/rc")"
  if [ "$got" = "$2" ]; then ok "$1"; else no "$1" "exit $got, want $2; stderr: $(head -c 300 "$C/err")"; fi
}
git_calls() { wc -l < "$C/git.log" | tr -d ' '; }
first_line_of() { grep -nxF -- "$2" "$1" | head -1 | cut -d: -f1; }
count_lines() { grep -cxF -- "$2" "$1" || true; }

BEGIN_MARKER="<!-- BEGIN stride-ideation -->"
END_MARKER="<!-- END stride-ideation -->"

# A user's own project that looks like a bundle to a naive check.
make_lookalike_project() {
  mkdir -p "$1/skills/my-own-skill" "$1/agents"
  printf '# My project notes\nKeep this line.\n' > "$1/AGENTS.md"
  printf 'my skill\n' > "$1/skills/my-own-skill/SKILL.md"
  printf 'my agent\n' > "$1/agents/my-agent.md"
  printf -- '- **API Token:** `not-a-real-token`\n' > "$1/.stride_auth.md"
}

# --- 1. piped stdin from a project with its own AGENTS.md and skills/ ----------

printf 'Piped install (curl | bash) from a look-alike project\n'
mkdir -p "$TMP/piped/project"
make_lookalike_project "$TMP/piped/project"
run_install piped piped
rc_is "piped: exits 0" 0
if grep -q 'unbound variable' "$C/err"; then no "piped: no 'unbound variable' message" "$(cat "$C/err")"; else ok "piped: no 'unbound variable' message"; fi
check "piped: the bundle is cloned (git clone ran once)" [ "$(git_calls)" = "1" ]
check "piped: /stridify command installed" [ -f "$P/.opencode/commands/stridify.md" ]
check "piped: /ideate command installed" [ -f "$P/.opencode/commands/ideate.md" ]
check "piped: the user's own skill is NOT copied" [ ! -e "$P/.opencode/skills/my-own-skill" ]
check "piped: the user's own agent is NOT copied" [ ! -e "$P/.opencode/agents/my-agent.md" ]
check "piped: the bundle's skill is installed" [ -f "$P/.opencode/skills/stride-ideation/SKILL.md" ]
check "piped: helpers land in .opencode/stride-ideation/lib" [ -x "$P/.opencode/stride-ideation/lib/filename.sh" ]
check "piped: fixtures land in .opencode/stride-ideation/fixtures" [ -n "$(ls "$P/.opencode/stride-ideation/fixtures")" ]
check "piped: nothing is written to the shared .opencode/lib" [ ! -e "$P/.opencode/lib" ]
check "piped: nothing is written to the shared .opencode/fixtures" [ ! -e "$P/.opencode/fixtures" ]
check "piped: the user's AGENTS.md text stays OUTSIDE the managed block" \
  [ "$(head -n 2 "$P/AGENTS.md")" = "$(printf '# My project notes\nKeep this line.')" ]
check "piped: the managed block is appended after the user's text" \
  [ "$(first_line_of "$P/AGENTS.md" "$BEGIN_MARKER")" -gt 2 ]
check "piped: .stride_auth.md is never copied" [ -z "$(find "$P/.opencode" -name '.stride_auth.md')" ]
CLONE_DEST="$(head -n 1 "$C/git.log.dest")"
check "piped: the clone went to a temp dir outside the project" [ "${CLONE_DEST#"$P"}" = "$CLONE_DEST" ]
check "piped: the clone temp dir is removed afterwards" [ ! -e "$(dirname "$CLONE_DEST")" ]

# --- 2. run from a local checkout -----------------------------------------------

printf '\nLocal install (./install.sh) into a fresh project\n'
run_install local local
rc_is "local: exits 0" 0
check "local: the checkout itself is the source (git never runs)" [ "$(git_calls)" = "0" ]
check "local: commands installed" [ -f "$P/.opencode/commands/stridify.md" ]
check "local: agents installed" [ -n "$(ls "$P/.opencode/agents/"*.md 2>/dev/null)" ]
check "local: helpers land in .opencode/stride-ideation/lib" [ -x "$P/.opencode/stride-ideation/lib/ship.sh" ]
check "local: fixtures stay a sibling of lib (../fixtures resolves)" \
  [ -d "$P/.opencode/stride-ideation/lib/../fixtures" ]
check "local: AGENTS.md is created starting with the managed block" \
  [ "$(first_line_of "$P/AGENTS.md" "$BEGIN_MARKER")" = "1" ]
check "local: the summary names the helper directory" grep -qF '.opencode/stride-ideation/lib/' "$C/out"
check "local: no notice on a fresh install" [ -z "$(grep -F 'Note:' "$C/out")" ]

# --- 3. re-install is idempotent and preserves user content ---------------------

printf '\nRe-install over an existing install\n'
printf '\nMy note after the block.\n' >> "$P/AGENTS.md"
cp "$P/AGENTS.md" "$C/agents-before"
(cd "$P" && PATH="$TMP/bin:$PATH" HOME="$H" FAKE_GIT_LOG="$C/git.log" FAKE_GIT_SRC="$BUNDLE" \
  bash "$INSTALL" > "$C/out2" 2> "$C/err2")
check "reinstall: exits 0" [ "$?" = "0" ]
check "reinstall: still exactly one BEGIN marker" [ "$(count_lines "$P/AGENTS.md" "$BEGIN_MARKER")" = "1" ]
check "reinstall: still exactly one END marker" [ "$(count_lines "$P/AGENTS.md" "$END_MARKER")" = "1" ]
check "reinstall: the user's note after the block survives" grep -qxF 'My note after the block.' "$P/AGENTS.md"
check "reinstall: AGENTS.md is byte-identical to before" cmp -s "$C/agents-before" "$P/AGENTS.md"

# --- 4. legacy flat helpers are left alone and named once -----------------------

printf '\nLegacy flat .opencode/lib from an older install\n'
mkdir -p "$TMP/legacy/project/.opencode/lib" "$TMP/legacy/project/.opencode/fixtures"
printf 'legacy copy\n' > "$TMP/legacy/project/.opencode/lib/filename.sh"
printf 'sibling bundle file\n' > "$TMP/legacy/project/.opencode/lib/sibling-bundle.sh"
run_install legacy local
rc_is "legacy: exits 0" 0
check "legacy: the old .opencode/lib/filename.sh is untouched" \
  [ "$(cat "$P/.opencode/lib/filename.sh")" = "legacy copy" ]
check "legacy: a sibling bundle's file is untouched" \
  [ "$(cat "$P/.opencode/lib/sibling-bundle.sh")" = "sibling bundle file" ]
check "legacy: one notice line is printed" [ "$(grep -c 'Note: an older install' "$C/out")" = "1" ]
check "legacy: the notice names the leftover file" grep -qF '.opencode/lib/filename.sh' "$C/out"
if grep -qF 'sibling-bundle.sh' "$C/out"; then no "legacy: the notice does not name another bundle's file"; else ok "legacy: the notice does not name another bundle's file"; fi
check "legacy: the new copy is in .opencode/stride-ideation/lib" \
  cmp -s "$BUNDLE/lib/filename.sh" "$P/.opencode/stride-ideation/lib/filename.sh"

# --- 5. global mode ------------------------------------------------------------

printf '\nGlobal install (--global) with HOME in a scratch dir\n'
run_install global local --global
rc_is "global: exits 0" 0
G="$H/.config/opencode"
check "global: commands under \$HOME/.config/opencode" [ -f "$G/commands/stridify.md" ]
check "global: helpers under \$HOME/.config/opencode/stride-ideation/lib" [ -x "$G/stride-ideation/lib/filename.sh" ]
check "global: fixtures under \$HOME/.config/opencode/stride-ideation/fixtures" [ -d "$G/stride-ideation/fixtures" ]
check "global: AGENTS.md at the config root" grep -qxF "$BEGIN_MARKER" "$G/AGENTS.md"
check "global: no .opencode/ in the current project" [ ! -e "$P/.opencode" ]
check "global: no AGENTS.md in the current project" [ ! -e "$P/AGENTS.md" ]
check "global: prints the folder before and after" [ "$(grep -cxF -e "Installing Stride Ideation for OpenCode into $G/ (global)..." -e "Installed into $G:" "$C/out")" = "2" ]
check "global: no notice on a fresh install" [ -z "$(grep -F 'Note:' "$C/out")" ]

# --- 6. an orphaned BEGIN marker appends, never truncates -----------------------

printf '\nAGENTS.md with an orphaned BEGIN marker\n'
mkdir -p "$TMP/orphan/project"
printf 'Before.\n%s\nAfter the orphan.\n' "$BEGIN_MARKER" > "$TMP/orphan/project/AGENTS.md"
cp "$TMP/orphan/project/AGENTS.md" "$TMP/orphan/agents-before"
run_install orphan local
rc_is "orphan: exits 0" 0
check "orphan: the original content is kept as a prefix" \
  [ "$(head -n 3 "$P/AGENTS.md")" = "$(cat "$TMP/orphan/agents-before")" ]
check "orphan: the block is appended (END marker now present)" grep -qxF "$END_MARKER" "$P/AGENTS.md"

# --- 7. a clone that is not this bundle installs nothing ------------------------

printf '\nPiped install whose download is not the bundle\n'
mkdir -p "$TMP/notbundle-src/skills/x"
printf 'impostor\n' > "$TMP/notbundle-src/AGENTS.md"
FAKE_SRC="$TMP/notbundle-src" run_install notbundle piped
rc_is "not-bundle: exits 1" 1
check "not-bundle: says nothing was installed" grep -qF 'nothing was installed' "$C/err"
check "not-bundle: no .opencode directory is created" [ ! -e "$P/.opencode" ]
check "not-bundle: no AGENTS.md is written" [ ! -e "$P/AGENTS.md" ]

# --- 8. global mode with XDG_CONFIG_HOME -----------------------------------------

printf '\nGlobal install with XDG_CONFIG_HOME set\n'
files_in() { (cd "$1" && find . -type f | sort); }
files_in "$G" > "$TMP/global files"

# A folder that does not exist yet, with a space and a [ in its name.
X="$TMP/xdg/my [own] settings/deep"
RUN_XDG="$X" run_install xdg local --global
rc_is "xdg: exits 0" 0
check "xdg: every file is in the opencode folder below it" [ "$(files_in "$X/opencode")" = "$(cat "$TMP/global files")" ]
check "xdg: that is more than nothing" [ "$(grep -c . "$TMP/global files")" -gt 15 ]
check "xdg: nothing is written under the home folder" [ -z "$(ls -A "$H")" ]
check "xdg: nothing is written in the current project" [ -z "$(ls -A "$P")" ]
check "xdg: prints the folder before and after" [ "$(grep -cxF -e "Installing Stride Ideation for OpenCode into $X/opencode/ (global)..." -e "Installed into $X/opencode:" "$C/out")" = "2" ]
check "xdg: no notice on a fresh install" [ -z "$(grep -F 'Note:' "$C/out")" ]

# goes_home <case> <value> <notes> — with this XDG_CONFIG_HOME the install goes to ~/.config/opencode.
goes_home() {
  RUN_XDG="$2" run_install "$1" local --global
  rc_is "$1: exits 0" 0
  check "$1: every file is in ~/.config/opencode" [ "$(files_in "$H/.config/opencode" 2>/dev/null)" = "$(cat "$TMP/global files")" ]
  check "$1: nothing is written in the current project" [ -z "$(ls -A "$P")" ]
  check "$1: a note only when a value is ignored" [ "$(grep -cF 'Note: XDG_CONFIG_HOME does not hold an absolute path' "$C/out")" = "$3" ]
  check "$1: prints the folder it used" grep -qxF "Installed into $H/.config/opencode:" "$C/out"
}
goes_home "xdg empty" "" 0
goes_home "xdg relative" "settings" 1
goes_home "xdg relative with a dot" "./settings" 1
# With a real cygpath, in Git Bash, this would install into the real C:\settings.
command -v cygpath >/dev/null 2>&1 || goes_home "xdg Windows path with no cygpath" 'C:\settings' 1

RUN_XDG="$TMP/slash/" run_install "xdg slash" local --global
check "xdg slash: a slash at its end is not doubled" grep -qxF "Installed into $TMP/slash/opencode:" "$C/out"

# Git Bash hands on a Windows path, and has cygpath to turn it round.
mkdir -p "$TMP/cygbin"
printf '#!/bin/sh\n[ "$1 $2" = "-u C:%ssettings" ] && printf "%%s\\n" "%s"\n' '\\' "$TMP/from windows" > "$TMP/cygbin/cygpath"
chmod +x "$TMP/cygbin/cygpath"
PATH="$TMP/cygbin:$PATH" RUN_XDG='C:\settings' run_install "xdg cygpath" local --global
check "xdg cygpath: a Windows path is used in Git Bash" [ -f "$TMP/from windows/opencode/commands/stridify.md" ]
check "xdg cygpath: nothing is written under the home folder" [ -z "$(ls -A "$H")" ]

printf '#!/bin/sh\n[ "$1 $2" = "-u %s%sserver%sshare" ] && printf "%%s\\n" "%s"\n' '\\' '\\' '\\' "$TMP/from a share" > "$TMP/cygbin/cygpath"
PATH="$TMP/cygbin:$PATH" RUN_XDG='\\server\share' run_install "xdg share" local --global
check "xdg cygpath: a network share is used in Git Bash" [ -f "$TMP/from a share/opencode/commands/stridify.md" ]

RUN_XDG="$TMP/unused config" run_install "xdg project" local
rc_is "project install with XDG_CONFIG_HOME: exits 0" 0
check "project install with XDG_CONFIG_HOME: the same files as without it" diff -r "$TMP/local/project/.opencode" "$P/.opencode"
check "project install with XDG_CONFIG_HOME: prints the same as without it" cmp -s "$TMP/local/out" "$C/out"
check "project install with XDG_CONFIG_HOME: writes nothing there" [ ! -e "$TMP/unused config" ]
check "project install with XDG_CONFIG_HOME: writes nothing under the home folder" [ -z "$(ls -A "$H")" ]

# --- 9. an older global install in ~/.config/opencode ----------------------------

printf '\nAn older global install in ~/.config/opencode after XDG_CONFIG_HOME is set\n'
run_install older local --global
printf 'mine\n' > "$H/.config/opencode/commands/mine.md"
printf 'my own edit\n' >> "$H/.config/opencode/commands/ideate.md"
cp -R "$H/.config/opencode" "$C/before"
RUN_XDG="$TMP/older config" run_install older local --global
rc_is "older global: exits 0" 0
check "older global: not one of its files is changed or removed" diff -r "$C/before" "$H/.config/opencode"
check "older global: the new install is complete" [ "$(files_in "$TMP/older config/opencode")" = "$(cat "$TMP/global files")" ]
check "older global: one notice line is printed" [ "$(grep -c 'Note:' "$C/out")" = "1" ]
NOTICE="$(grep 'Note: another global install' "$C/out")"
for rel in commands/ideate.md commands/stridify.md agents/requirements-decomposer.md agents/requirements-reviewer.md skills/stride-ideation stride-ideation; do
  check "older global: the notice names $rel" grep -qF "$H/.config/opencode/$rel" <<< "$NOTICE"
done
check "older global: the notice does not name the person's own command" [ "${NOTICE#*mine.md}" = "$NOTICE" ]
RUN_XDG="$H/.config" run_install older local --global
check "older global: no notice when XDG_CONFIG_HOME is ~/.config itself" [ -z "$(grep -F 'Note:' "$C/out")" ]

mkdir -p "$TMP/linked/home" "$TMP/linked config"
ln -s "$TMP/linked config" "$TMP/linked/home/.config"
RUN_XDG="$TMP/linked config" run_install linked local --global
rc_is "linked folder: exits 0" 0
check "linked folder: no notice when ~/.config is a link to XDG_CONFIG_HOME" [ -z "$(grep -F 'Note:' "$C/out")" ]

# --- 10. what is installed in stride-ideation/lib --------------------------------

printf '\nThe installed helpers\n'
# A source folder where the tests and the helpers have run.
mkdir -p "$TMP/used source"
cp -R "$BUNDLE/AGENTS.md" "$BUNDLE/commands" "$BUNDLE/skills" "$BUNDLE/agents" "$BUNDLE/lib" "$BUNDLE/fixtures" "$TMP/used source/"
mkdir -p "$TMP/used source/lib/__pycache__"
printf 'cache\n' > "$TMP/used source/lib/__pycache__/planted.pyc"
FAKE_SRC="$TMP/used source" run_install helpers piped
rc_is "helpers: exits 0" 0
PKG="$P/.opencode/stride-ideation"
left_out() { find "$1" -name 'test-*' -o -name both_shells.sh -o -name __pycache__; }
check "helpers: the source holds what must stay behind" [ "$(left_out "$TMP/used source/lib" | wc -l)" -gt 30 ]
check "helpers: no test suite and no __pycache__ is installed" [ -z "$(left_out "$PKG")" ]
NAMED="$(grep -ohE '\$STI_LIB/[a-z_]+\.[a-z0-9]+' "$BUNDLE/commands/"*.md | sort -u)"
check "helpers: the commands name several" [ "$(grep -c . <<< "$NAMED")" -ge 5 ]
for helper in $NAMED; do
  helper="${helper##*/}"
  check "helpers: $helper, which the commands name, is installed" cmp -s "$BUNDLE/lib/$helper" "$PKG/lib/$helper"
done
SMOKE="$(cd "$P" && env -u PYTHONDONTWRITEBYTECODE bash "$PKG/lib/run_smoke_test.sh" 2>&1)"
check "helpers: the smoke test runs from the install" [ "$?" = "0" ]
check "helpers: and passes its tests there" grep -qE '^[1-9][0-9]* passed, 0 failed$' <<< "$SMOKE"
env -u PYTHONDONTWRITEBYTECODE python3 "$PKG/lib/ship_support.py" strip "$PKG/fixtures/2026-05-12T120000-dark-mode-toggle-stride-batch.json" "$C/payload.json"
check "helpers: ship_support.py strip runs from the install" [ -s "$C/payload.json" ]
check "helpers: running them leaves no __pycache__" [ -z "$(left_out "$PKG")" ]

# --- 11. an update over an install that has the test files -----------------------

printf '\nAn update over an install that has the test files\n'
OLD_LIB="$TMP/oldtests/project/.opencode/stride-ideation/lib"
mkdir -p "$OLD_LIB/__pycache__"
for f in test-ship.sh test-draft.ps1 both_shells.sh __pycache__/ship.pyc filename.sh; do printf 'old %s\n' "$f" > "$OLD_LIB/$f"; done
run_install oldtests local
rc_is "old tests: exits 0" 0
for f in test-ship.sh test-draft.ps1 both_shells.sh __pycache__/ship.pyc; do
  check "old tests: $f is left alone" [ "$(cat "$OLD_LIB/$f")" = "old $f" ]
done
check "old tests: a helper is updated" cmp -s "$BUNDLE/lib/filename.sh" "$OLD_LIB/filename.sh"
check "old tests: no other test file is added" [ "$(ls "$OLD_LIB" | grep -c '^test-')" = "2" ]
check "old tests: one notice line is printed" [ "$(grep -c 'Note:' "$C/out")" = "1" ]
NOTICE="$(grep "Note: an earlier install copied this bundle's own tests" "$C/out")"
for f in test-ship.sh test-draft.ps1 both_shells.sh __pycache__; do
  check "old tests: the notice names $f" grep -qF ".opencode/stride-ideation/lib/$f" <<< "$NOTICE"
done
check "old tests: the notice names no helper" [ "${NOTICE#*filename.sh}" = "$NOTICE" ]

# --- summary -----------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
