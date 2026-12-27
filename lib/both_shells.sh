#!/usr/bin/env bash
# Shared by the test suites that source a helper or run a command block: runs
# them in zsh as well as bash. OpenCode runs commands in the person's own
# shell, which is zsh on a Mac, so a suite that only runs bash proves nothing
# there. Source this file; it is not a suite and prints nothing on its own.
#
# A suite that sources it must have $TMP, $PASS and $FAIL set, and end with
# "$PASS passed, $FAIL failed$ZSH_NOTE". Three modes, in $STI_SHELL_MODE:
#
#   (empty)    the run a person starts, in bash; it then starts the other two
#   zsh        zsh with no start-up files
#   zsh-busy   zsh with a start-up file that turns on the options people set
#
# When zsh is not installed the suite prints SKIP and says so in its last
# line. Nothing is counted as passed for zsh.

STI_SHELL_MODE="${STI_SHELL_MODE:-}"
# Tests set STI_ZSH to an empty value to act as a machine without zsh.
STI_ZSH="${STI_ZSH-$(command -v zsh 2>/dev/null || true)}"
ZSH_NOTE=""

busy_zdotdir() { # print a ZDOTDIR whose .zshenv is a busy one
  if [ ! -d "$TMP/busy zdotdir" ]; then
    mkdir -p "$TMP/busy zdotdir"
    printf '%s\n' \
      'setopt no_unset extended_glob no_clobber null_glob sh_word_split' \
      'setopt glob_subst ksh_arrays pipe_fail' \
      "alias grep='grep --color=auto'" > "$TMP/busy zdotdir/.zshenv"
  fi
  printf '%s' "$TMP/busy zdotdir"
}

# The same, plus what a command block must also survive: wrappers, hooks and
# aliases that change what common commands do. Not for a sourced suite, whose
# own test code would run into them.
busiest_zdotdir() {
  if [ ! -d "$TMP/busiest zdotdir" ]; then
    mkdir -p "$TMP/busiest zdotdir"
    { cat "$(busy_zdotdir)/.zshenv"
      printf '%s\n' \
        'git() { : "$STI_NOT_SET"; command git $argv }' \
        'mkdir() { : "$STI_NOT_SET"; command mkdir "$@" }' \
        'tr() { : "$STI_NOT_SET"; command tr "$@" }' \
        'chpwd() { print from chpwd }' \
        'TRAPEXIT() { print from TRAPEXIT }' \
        'zshexit() { print from zshexit }' \
        "alias rm=false grep=false sed=false cd=false git=false cat='cat -n'" \
        'setopt err_exit err_return'
    } > "$TMP/busiest zdotdir/.zshenv"
  fi
  printf '%s' "$TMP/busiest zdotdir"
}

run_script_in() { # run_script_in <bash|zsh|zsh-busy> <script> [args...]
  local mode="$1"; shift
  case "$mode" in
    bash) bash --noprofile --norc "$@" ;;
    zsh) "$STI_ZSH" -f "$@" ;;
    zsh-busy) ZDOTDIR="$(busy_zdotdir)" "$STI_ZSH" "$@" ;;
  esac
}

# fragment_command <script file> — sets FRAG_CMD to the command that runs one
# command block in a brand-new shell for the current mode, the way OpenCode
# does: zsh gets the text with -c. Use it as: env -i ... "${FRAG_CMD[@]}".
fragment_command() {
  case "$STI_SHELL_MODE" in
    zsh) FRAG_CMD=("$STI_ZSH" -f -u -c "$(cat "$1")") ;;
    zsh-busy) FRAG_CMD=(env ZDOTDIR="$(busiest_zdotdir)" "$STI_ZSH" -u -c "$(cat "$1")") ;;
    *) FRAG_CMD=(bash --noprofile --norc -u "$1") ;;
  esac
}

# rerun_in_zsh <suite file> <sourced|blocks> — run the whole suite again in
# both zsh modes and add its tests to the totals. A `sourced` suite is run BY
# zsh; a `blocks` suite stays in bash and runs its command blocks in zsh. A
# zsh run must pass exactly as many tests as bash did, so one that stops early
# or runs nothing is a failure.
rerun_in_zsh() {
  local suite="$1" kind="$2" want="$(( PASS + FAIL ))" mode runner out rc
  [ -z "$STI_SHELL_MODE" ] || return 0
  if [ -z "$STI_ZSH" ]; then
    ZSH_NOTE=" (zsh skipped: not installed)"
    printf '\nSKIP  zsh is not installed, so nothing here was tested in zsh\n'
    return 0
  fi
  for mode in zsh zsh-busy; do
    runner="$mode"
    if [ "$kind" = blocks ]; then runner=bash; fi
    out="$(export STI_ZSH STI_SHELL_MODE="$mode"; run_script_in "$runner" "$suite" 2>&1)"
    rc=$?
    printf '\n%s\n' "$out" | sed "s/^/[$mode] /"
    if [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" = "$want passed, 0 failed" ]; then
      PASS=$(( PASS + want ))
      printf 'All %d tests pass in %s\n' "$want" "$mode"
    else
      FAIL=$(( FAIL + 1 ))
      printf 'FAIL  %s: want %d passed, 0 failed and exit 0, got exit %s\n' "$mode" "$want" "$rc"
    fi
  done
}

# same_in_zsh <label> <script> [args...] — the script prints the same bytes
# (stdout and stderr together) and exits the same way in bash and in both zsh
# modes. Each run starts in a fresh empty directory, so use relative paths.
same_in_zsh() {
  local label="$1" want got mode; shift
  if [ -n "$STI_SHELL_MODE" ] || [ -z "$STI_ZSH" ]; then return 0; fi
  want="$(cd "$(mktemp -d "$TMP/same.XXXXXX")" && run_script_in bash "$@" 2>&1; printf '\nexit=%s' "$?")"
  for mode in zsh zsh-busy; do
    got="$(cd "$(mktemp -d "$TMP/same.XXXXXX")" && run_script_in "$mode" "$@" 2>&1; printf '\nexit=%s' "$?")"
    if [ "$got" = "$want" ]; then
      PASS=$(( PASS + 1 ))
      printf 'PASS  %s (%s)\n' "$label" "$mode"
    else
      FAIL=$(( FAIL + 1 ))
      printf 'FAIL  %s (%s)\n' "$label" "$mode"
      printf '%s\n' "$want" > "$TMP/same.want"
      printf '%s\n' "$got" | diff "$TMP/same.want" - | head -n 10 | sed 's/^/      /'
    fi
  done
}
