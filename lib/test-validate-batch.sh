#!/usr/bin/env bash
# Unit tests for lib/validate_batch.py.
#
# Each test feeds a fixture JSON document to the validator and asserts the
# expected outcome (zero exit + no output for valid docs; non-zero exit with
# a matching error substring for invalid docs).
#
# Run:
#   ./lib/test-validate-batch.sh
#
# Exits 0 on success, non-zero on failure. Prints one-line per-test status.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VALIDATOR="${SCRIPT_DIR}/validate_batch.py"

PASS=0
FAIL=0
TMP=""

cleanup() {
  if [ -n "$TMP" ] && [ -d "$TMP" ]; then
    rm -rf "$TMP"
  fi
}
trap cleanup EXIT

TMP="$(mktemp -d)"
# The validator opens the .env files of the project it runs in, so run it in an
# empty one, not in the caller's.
mkdir -p "$TMP/empty/.git"
cd "$TMP/empty" || exit 1

assert_ok() {
  # Validator must exit 0 with no stderr output.
  local label="$1"
  local fixture="$2"
  local stderr
  if stderr="$(python3 "$VALIDATOR" "$fixture" 2>&1 >/dev/null)"; then
    if [ -z "$stderr" ]; then
      PASS=$(( PASS + 1 ))
      printf 'PASS  %s\n' "$label"
    else
      FAIL=$(( FAIL + 1 ))
      printf 'FAIL  %s\n      unexpected stderr: %s\n' "$label" "$stderr"
    fi
  else
    FAIL=$(( FAIL + 1 ))
    printf 'FAIL  %s\n      exit code != 0; stderr: %s\n' "$label" "$stderr"
  fi
}

assert_fails_with() {
  # Validator must exit non-zero AND stderr must contain the substring.
  local label="$1"
  local fixture="$2"
  local needle="$3"
  local stderr
  if stderr="$(python3 "$VALIDATOR" "$fixture" 2>&1 >/dev/null)"; then
    FAIL=$(( FAIL + 1 ))
    printf 'FAIL  %s\n      expected exit != 0 but got 0\n' "$label"
    return
  fi
  if printf '%s' "$stderr" | grep -Fq "$needle"; then
    PASS=$(( PASS + 1 ))
    printf 'PASS  %s\n' "$label"
  else
    FAIL=$(( FAIL + 1 ))
    printf 'FAIL  %s\n      expected substring: %s\n      actual stderr:      %s\n' \
      "$label" "$needle" "$stderr"
  fi
}

# --- (a) parse_error -------------------------------------------------------

cat > "$TMP/parse_error.json" <<'EOF'
{ this is not json
EOF
assert_fails_with "(a) parse error — invalid JSON exits with parse failure" \
  "$TMP/parse_error.json" \
  "JSON parse failed"

# --- (b) wrong_root_key ----------------------------------------------------

cat > "$TMP/wrong_root_tasks.json" <<'EOF'
{"tasks": [{"title": "x"}]}
EOF
assert_fails_with "(b) wrong root key 'tasks' — dedicated error message" \
  "$TMP/wrong_root_tasks.json" \
  "root key 'tasks' is the most common batch-API mistake"

cat > "$TMP/wrong_root_batch.json" <<'EOF'
{"batch": []}
EOF
assert_fails_with "(b) wrong root key 'batch' — named in error" \
  "$TMP/wrong_root_batch.json" \
  "missing the required 'goals' array"

# --- (c) empty_goals -------------------------------------------------------

cat > "$TMP/empty_goals.json" <<'EOF'
{"goals": []}
EOF
assert_fails_with "(c) empty goals array exits with under-specification hint" \
  "$TMP/empty_goals.json" \
  "empty array"

cat > "$TMP/goals_not_array.json" <<'EOF'
{"goals": {"title": "oops"}}
EOF
assert_fails_with "(c) goals as object — must be an array" \
  "$TMP/goals_not_array.json" \
  "must be an array"

# --- (d) goal_missing_field ------------------------------------------------

cat > "$TMP/missing_title.json" <<'EOF'
{"goals": [{"type": "goal", "tasks": []}]}
EOF
assert_fails_with "(d) goal missing title — names the field" \
  "$TMP/missing_title.json" \
  "goals[0] is missing required field 'title'"

cat > "$TMP/missing_tasks.json" <<'EOF'
{"goals": [{"title": "T", "type": "goal"}]}
EOF
assert_fails_with "(d) goal missing tasks — names the field" \
  "$TMP/missing_tasks.json" \
  "goals[0] is missing required field 'tasks'"

cat > "$TMP/empty_tasks.json" <<'EOF'
{"goals": [{"title": "T", "type": "goal", "tasks": []}]}
EOF
assert_fails_with "(d) goal with empty tasks array fails" \
  "$TMP/empty_tasks.json" \
  "goals[0].tasks is empty"

# --- (e) bad_dependency_index ---------------------------------------------

cat > "$TMP/dep_out_of_range.json" <<'EOF'
{
  "goals": [
    {
      "title": "Test goal",
      "type": "goal",
      "tasks": [
        {"title": "First", "type": "work", "dependencies": []},
        {"title": "Second", "type": "work", "dependencies": [5]}
      ]
    }
  ]
}
EOF
assert_fails_with "(e) dependency index out of range — names the failing path" \
  "$TMP/dep_out_of_range.json" \
  "goals[0].tasks[1].dependencies references index 5 but goal only has 2 tasks"

cat > "$TMP/dep_forward_ref.json" <<'EOF'
{
  "goals": [
    {
      "title": "Test goal",
      "type": "goal",
      "tasks": [
        {"title": "First", "type": "work", "dependencies": [1]},
        {"title": "Second", "type": "work", "dependencies": []}
      ]
    }
  ]
}
EOF
assert_fails_with "(e) forward-reference dependency fails" \
  "$TMP/dep_forward_ref.json" \
  "must point to an earlier sibling"

cat > "$TMP/dep_self_ref.json" <<'EOF'
{
  "goals": [
    {
      "title": "Test goal",
      "type": "goal",
      "tasks": [
        {"title": "First", "type": "work", "dependencies": [0]}
      ]
    }
  ]
}
EOF
assert_fails_with "(e) self-reference dependency fails" \
  "$TMP/dep_self_ref.json" \
  "must point to an earlier sibling"

cat > "$TMP/dep_negative.json" <<'EOF'
{
  "goals": [
    {
      "title": "Test goal",
      "type": "goal",
      "tasks": [
        {"title": "First", "type": "work", "dependencies": [-1]}
      ]
    }
  ]
}
EOF
assert_fails_with "(e) negative dependency index fails" \
  "$TMP/dep_negative.json" \
  "is negative"

# --- happy paths -----------------------------------------------------------

cat > "$TMP/valid_minimal.json" <<'EOF'
{
  "decomposition_notes": "Single goal; no cross-goal deps.",
  "goals": [
    {
      "title": "Minimal goal",
      "type": "goal",
      "tasks": [
        {"title": "First task", "type": "work", "dependencies": []}
      ]
    }
  ]
}
EOF
assert_ok "valid minimal document with one goal and one task" \
  "$TMP/valid_minimal.json"

cat > "$TMP/valid_chained_deps.json" <<'EOF'
{
  "goals": [
    {
      "title": "Chained deps",
      "type": "goal",
      "tasks": [
        {"title": "First", "type": "work", "dependencies": []},
        {"title": "Second", "type": "work", "dependencies": [0]},
        {"title": "Third", "type": "work", "dependencies": [0, 1]}
      ]
    }
  ]
}
EOF
assert_ok "valid document with chained sibling dependencies" \
  "$TMP/valid_chained_deps.json"

cat > "$TMP/valid_string_dep.json" <<'EOF'
{
  "goals": [
    {
      "title": "String identifier dep",
      "type": "goal",
      "tasks": [
        {"title": "First", "type": "work", "dependencies": ["W47"]}
      ]
    }
  ]
}
EOF
assert_ok "valid: string identifier dependencies are not bounds-checked" \
  "$TMP/valid_string_dep.json"

cat > "$TMP/stray_tasks.json" <<'EOF'
{"goals": [{"title": "G", "type": "goal", "tasks": [{"title": "T", "type": "work"}]}], "tasks": [{"title": "Lost", "type": "work"}]}
EOF
assert_fails_with "(b) stray root 'tasks' alongside 'goals' fails" \
  "$TMP/stray_tasks.json" "stray 'tasks' key alongside 'goals'"

cat > "$TMP/task_no_title.json" <<'EOF'
{"goals": [{"title": "G", "type": "goal", "tasks": [{"type": "work"}]}]}
EOF
assert_fails_with "(d) task missing title — names the field" \
  "$TMP/task_no_title.json" "goals[0].tasks[0] is missing required field 'title'"

cat > "$TMP/task_no_type.json" <<'EOF'
{"goals": [{"title": "G", "type": "goal", "tasks": [{"title": "T"}]}]}
EOF
assert_fails_with "(d) task missing type — names the field" \
  "$TMP/task_no_type.json" "goals[0].tasks[0] is missing required field 'type'"

cat > "$TMP/task_blank_title.json" <<'EOF'
{"goals": [{"title": "G", "type": "goal", "tasks": [{"title": "  ", "type": "work"}]}]}
EOF
assert_fails_with "(d) task with a blank title fails" \
  "$TMP/task_blank_title.json" "goals[0].tasks[0].title must be a non-empty string"

cat > "$TMP/task_type_goal.json" <<'EOF'
{"goals": [{"title": "G", "type": "goal", "tasks": [{"title": "T", "type": "goal"}]}]}
EOF
assert_fails_with "(d) task of type 'goal' fails" \
  "$TMP/task_type_goal.json" "goals[0].tasks[0].type is 'goal'"

cat > "$TMP/task_type_bad.json" <<'EOF'
{"goals": [{"title": "G", "type": "goal", "tasks": [{"title": "T", "type": "feature"}]}]}
EOF
assert_fails_with "(d) task of an unknown type fails" \
  "$TMP/task_type_bad.json" "goals[0].tasks[0].type must be 'work' or 'defect'"

cat > "$TMP/task_not_object.json" <<'EOF'
{"goals": [{"title": "G", "type": "goal", "tasks": ["just a string"]}]}
EOF
assert_fails_with "(d) a non-object task fails" \
  "$TMP/task_not_object.json" "goals[0].tasks[0] must be an object"

# --- (f) secret_in_batch ---------------------------------------------------
# A project with made-up secrets; the validator runs in one of its folders.

SECRETS="$TMP/project"
mkdir -p "$SECRETS/.git" "$SECRETS/config" "$SECRETS/apps/web" "$SECRETS/node_modules/pkg"
cat > "$SECRETS/.env" <<'EOF'
# a comment
export API_KEY="made-up-key-0001" # quoted
APP_NAME=made-up-name-0002
DB_PASSWORD=short
AUTH_URL=https://auth.example.invalid
DATABASE_URL=postgres://me:made-up-pw@db.example.invalid/app
CACHE_URL=redis://me:made-up-password-0006@cache.example.invalid
AUTH_PROVIDER=made-up-provider-0007
KEYBOARD_LAYOUT=made-up-layout-0008
SECRET_KEY_BASE=made-up-base-0009
BASIC_AUTH=made-up-basic-0010
API_KEYS=made-up-keys-0012
TOKEN2_OLD=made-up-token-0013
EOF
printf 'TOKEN=made-up-token-0003 # note\n' > "$SECRETS/config/.ENV.Production"
printf 'export API_TOKEN=made-up-token-0011\n' > "$SECRETS/.envrc"
printf 'APP_SECRET=made-up-secret-0004\n' > "$SECRETS/.env.example"
printf 'APP_SECRET=made-up-secret-0005\n' > "$SECRETS/node_modules/pkg/.env"

# secret_case <name> <text in the batch> <part of the message, or nothing for a pass>
secret_case() {
  local err rc ok=0
  printf '{"decomposition_notes": "see %s", "goals": [{"title": "G", "type": "goal", "tasks": [{"title": "T", "type": "work"}]}]}\n' "$2" > "$TMP/secret.json"
  err="$(cd "$SECRETS/apps/web" && python3 "$VALIDATOR" "$TMP/secret.json" 2>&1)" && rc=0 || rc=$?
  if [ -z "$3" ]; then
    [ "$rc" = 0 ] && [ -z "$err" ] && ok=1
  else
    case "$err" in
      *"$2"*) ;;
      *"$3"*) [ "$rc" = 1 ] && ok=1 ;;
    esac
  fi
  if [ "$ok" = 1 ]; then PASS=$((PASS + 1)); printf 'PASS  %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf 'FAIL  %s\n        exit %s: %s\n' "$1" "$rc" "$err"; fi
}
secret_case "(f) a quoted key from .env in a parent folder fails, and is not printed" "made-up-key-0001" "the value of API_KEY from ../../.env"
secret_case "(f) a token from an upper-case .env file in a subfolder fails" "made-up-token-0003" "the value of TOKEN from ../../config/.ENV.Production"
secret_case "(f) a token from an .envrc file fails" "made-up-token-0011" "the value of API_TOKEN from ../../.envrc"
secret_case "(f) an address with a password fails" "postgres://me:made-up-pw@db.example.invalid/app" "the value of DATABASE_URL"
secret_case "(f) the password of an address fails by itself" "made-up-password-0006" "the value of CACHE_URL"
secret_case "(f) a password under 12 characters in an address passes by itself" "made-up-pw" ""
secret_case "(f) a value whose name has a secret's word in the middle fails" "made-up-base-0009" "the value of SECRET_KEY_BASE"
secret_case "(f) a value whose name ends in auth fails" "made-up-basic-0010" "the value of BASIC_AUTH"
secret_case "(f) a value whose name has a secret's word in the plural fails" "made-up-keys-0012" "the value of API_KEYS"
secret_case "(f) a value whose name has a numbered secret's word fails" "made-up-token-0013" "the value of TOKEN2_OLD"
secret_case "(f) a plain setting whose name starts with auth passes" "made-up-provider-0007" ""
secret_case "(f) a plain setting whose name only holds the letters of key passes" "made-up-layout-0008" ""
secret_case "(f) a value whose name is no secret's passes" "made-up-name-0002" ""
secret_case "(f) a value too short to be told from a word passes" "short" ""
secret_case "(f) an address without a password passes" "https://auth.example.invalid" ""
secret_case "(f) a value from .env.example passes" "made-up-secret-0004" ""
secret_case "(f) a value from an installed package passes" "made-up-secret-0005" ""
if [ "$(id -u)" -ne 0 ]; then
  chmod 000 "$SECRETS/.env"
  secret_case "(f) an .env file that cannot be read fails the check" "nothing" "no secret from ../../.env"
  chmod 600 "$SECRETS/.env"
fi
# The smoke test's fixture holds this value, so only an empty project lets it pass.
printf 'SMOKE_TOKEN=2026-05-12T120000-dark-mode-toggle-requirements.md\n' > "$SECRETS/.env"
label="(f) the smoke test passes in another project, and does not open its .env files"
if smoke="$(cd "$SECRETS" && bash "$SCRIPT_DIR/run_smoke_test.sh" 2>&1)"; then
  PASS=$(( PASS + 1 )); printf 'PASS  %s\n' "$label"
else
  FAIL=$(( FAIL + 1 )); printf 'FAIL  %s\n%s\n' "$label" "$smoke"
fi

for f in "$SCRIPT_DIR"/../fixtures/*-stride-batch.json; do
  assert_ok "fixture still validates: $(basename "$f")" "$f"
done

# --- summary --------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
