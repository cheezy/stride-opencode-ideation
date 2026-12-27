#!/usr/bin/env bash
# Unit tests for the source_spec / source_spec_sha256 stamping logic used by
# /stridify, and for the check of the author it stamps on each goal.
#
# The stamping itself runs inside the slash-command body (commands/stridify.md
# Steps 6 and 8b), but these parts of it are testable in isolation:
#
#   1. The recorded SHA matches `shasum -a 256` of the supplied requirements
#      doc (canonical constant for a known fixture).
#   2. The lowercasing pipeline preserves expected hex (tr 'A-Z' 'a-z').
#   3. `validate_batch.py --stamped`, which Step 8d runs before its commit,
#      passes a batch with the author on every goal and nowhere else, and
#      refuses every other one.
#
# Run:
#   ./lib/test-stamping.sh
#
# Exits 0 on success, non-zero on failure.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

PASS=0
FAIL=0

assert_eq() {
  local label="$1"
  local actual="$2"
  local expected="$3"
  if [ "$actual" = "$expected" ]; then
    PASS=$(( PASS + 1 ))
    printf 'PASS  %s\n' "$label"
  else
    FAIL=$(( FAIL + 1 ))
    printf 'FAIL  %s\n      expected: %s\n      actual:   %s\n' "$label" "$expected" "$actual"
  fi
}

# --- canonical SHA for a known fixture ------------------------------------
#
# This SHA is the recorded constant for the dark-mode-toggle requirements
# fixture authored in W410. If you intentionally edit that fixture, recompute
# the SHA with `shasum -a 256 <path>` and update this constant in the same
# commit. Drift between this constant and the file's actual SHA means either
# (a) the fixture changed and the constant is stale, or (b) something in the
# hashing pipeline regressed and the recorded SHA no longer matches reality.

FIXTURE_PATH="${REPO_ROOT}/fixtures/2026-05-12T120000-dark-mode-toggle-requirements.md"
FIXTURE_EXPECTED_SHA="1d1198a484e67ddfbff4cc07a7f8ea3963bb966fa3ed3d79d0e6e3b69f13b1a3"

if [ ! -f "$FIXTURE_PATH" ]; then
  FAIL=$(( FAIL + 1 ))
  printf 'FAIL  fixture path missing: %s\n' "$FIXTURE_PATH"
else
  FIXTURE_ACTUAL_SHA="$(shasum -a 256 "$FIXTURE_PATH" | awk '{print $1}' | tr 'A-Z' 'a-z')"
  assert_eq "fixture SHA matches the recorded constant" \
    "$FIXTURE_ACTUAL_SHA" \
    "$FIXTURE_EXPECTED_SHA"
fi

# --- lowercasing of hex output --------------------------------------------
#
# The stamp must be lowercase hex so lib/drift_check.py compares it
# byte-for-byte. /stridify Step 6 now uses python3 hashlib (whose hexdigest is
# lowercase); this case keeps checking the shasum + `tr 'A-Z' 'a-z'` form that
# hand-run stamping uses. Validate that the lowercasing actually happens.

UPPER_HEX_SAMPLE="ABCDEF0123456789"
LOWER_HEX_EXPECTED="abcdef0123456789"
assert_eq "tr 'A-Z' 'a-z' lowercases hex" \
  "$(printf '%s' "$UPPER_HEX_SAMPLE" | tr 'A-Z' 'a-z')" \
  "$LOWER_HEX_EXPECTED"

# --- mixed-case hex roundtrip ---------------------------------------------
#
# A platform whose shasum returns mixed-case digits (rare, but observed on
# some BSD variants) should still produce a fully-lowercased value.

MIXED_HEX_SAMPLE="aBcDeF0123456789AbCdEf"
LOWER_MIXED_EXPECTED="abcdef0123456789abcdef"
assert_eq "mixed-case hex collapses to fully lowercase" \
  "$(printf '%s' "$MIXED_HEX_SAMPLE" | tr 'A-Z' 'a-z')" \
  "$LOWER_MIXED_EXPECTED"

# --- the author on each goal ----------------------------------------------

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
STAMPED="${REPO_ROOT}/fixtures/2026-05-12T120100-notifications-system-stride-batch.json"

# stamped_case <label> <exit code> <message or ''> <python>
# Stamps "Test Agent" on every goal of a batch of several goals, makes one more
# change to it (b the batch, g its first goal, t that goal's first task) and
# runs the check, in a folder without a .env file.
stamped_case() {
  local out rc
  python3 -c 'import json,sys
b = json.load(open(sys.argv[1], encoding="utf-8"))
for goal in b["goals"]: goal["created_by_agent"] = "Test Agent"
g = b["goals"][0]; t = g["tasks"][0]
exec(sys.argv[3])
json.dump(b, open(sys.argv[2], "w"))' "$STAMPED" "$TMP/batch.json" "$4"
  out="$(cd "$TMP" && python3 "${SCRIPT_DIR}/validate_batch.py" --stamped batch.json 2>&1 > /dev/null)"
  rc=$?
  assert_eq "$1" "$rc" "$2"
  if [ -n "$3" ]; then
    case "$out" in *"$3"*) assert_eq "$1: says so" "yes" "yes" ;; *) assert_eq "$1: says so" "$out" "$3" ;; esac
  fi
}
ONLY="names an agent too"
assert_eq "the batch of these cases has more than one goal" "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1], encoding="utf-8"))["goals"]) > 1)' "$STAMPED")" "True"
stamped_case "the stamp sets created_by_agent on every goal and on no task" 0 "" "pass"
stamped_case "a goal without the stamp is refused" 1 "goals[1].created_by_agent holds no name" "del b['goals'][1]['created_by_agent']"
stamped_case "an empty name is refused" 1 "goals[0].created_by_agent holds no name" "g['created_by_agent'] = ''"
stamped_case "a name of spaces is refused" 1 "goals[0].created_by_agent holds no name" "g['created_by_agent'] = '  '"
stamped_case "a name that is null is refused" 1 "goals[0].created_by_agent holds no name" "g['created_by_agent'] = None"
stamped_case "a created_by_agent from the agent left on one goal is refused" 1 "the goals name different agents" "g['created_by_agent'] = 'Made up'"
stamped_case "a created_by_agent from the agent left on the root is refused" 1 "created_by_agent $ONLY" "b['created_by_agent'] = 'Test Agent'"
stamped_case "an agent_name from the agent left on the root is refused" 1 "agent_name $ONLY" "b['agent_name'] = 'Test Agent'"
stamped_case "an agent_name from the agent left on a goal is refused" 1 "goals[0].agent_name $ONLY" "g['agent_name'] = 'Test Agent'"
stamped_case "a created_by_agent from the agent left on a task is refused" 1 "goals[0].tasks[0].created_by_agent $ONLY" "t['created_by_agent'] = 'Test Agent'"
stamped_case "an agent_name from the agent left on a task is refused" 1 "goals[0].tasks[0].agent_name $ONLY" "t['agent_name'] = 'Test Agent'"

# Without the option the same check lets an older batch file through, which
# has no author, so --batch can still send it.
(cd "$TMP" && python3 "${SCRIPT_DIR}/validate_batch.py" "$STAMPED" > /dev/null 2>&1)
assert_eq "an older batch without created_by_agent passes without --stamped" "$?" "0"
(cd "$TMP" && python3 "${SCRIPT_DIR}/validate_batch.py" --stamped > /dev/null 2> usage)
assert_eq "--stamped without a file gives the usage" "$? $(cat "$TMP/usage")" "2 usage: validate_batch.py [--stamped] <path-to-stride-batch.json>"

# --- summary --------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
