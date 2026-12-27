#!/usr/bin/env bash
# Unit tests for lib/validate_batch.py.
#
# Each test feeds a fixture JSON document to the validator and asserts the
# expected outcome (zero exit + nothing on stderr for valid docs; non-zero exit
# with a matching error substring for invalid docs). batch_case also checks
# stdout, where the warnings go; assert_ok does not look at it.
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

# A batch with every graded field, changed by one line of Python: b is the batch,
# g its goal and t its task. The .ps1 suite writes the same file.
cat > "$TMP/make.py" <<'EOF'
import json, sys

b = {
    "source_spec": "a.md",
    "source_spec_sha256": "0" * 64,
    "decomposition_notes": "One goal.",
    "goals": [{"title": "G", "type": "goal", "tasks": [{
        "title": "T",
        "type": "work",
        "acceptance_criteria": "It works",
        "testing_strategy": {"unit_tests": ["It works"]},
        "security_considerations": ["None: no input is touched"],
        "pitfalls": ["Do not guess"],
        "patterns_to_follow": "lib/a.py",
    }]}],
}
g = b["goals"][0]
t = g["tasks"][0]
exec(sys.argv[2])
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(b, f)
EOF

# batch_case <ok|warns|fails> <name> <change> [<expected line>...]
#   ok     exit 0, and no output at all
#   warns  exit 0, nothing on stderr, and exactly these warnings on stdout
#   fails  exit 1, nothing on stdout, and one line on stderr that holds the text
# Every made-up token holds Zq9, which no output may hold.
batch_case() {
  local kind="$1" label="$2" change="$3" want="" out err rc why="" line
  shift 3
  if [ "$kind" = warns ]; then
    for line in "$@"; do want="${want:+$want
}stride-ideation: warning: $line"; done
  fi
  python3 "$TMP/make.py" "$TMP/case.json" "$change" || why="the batch could not be made"
  out="$(python3 "$VALIDATOR" "$TMP/case.json" 2> "$TMP/case.err")" && rc=0 || rc=$?
  err="$(cat "$TMP/case.err")"
  [ "$out" = "$want" ] || why="$why stdout is not as expected;"
  if [ "$kind" = fails ]; then
    [ "$rc" = 1 ] || why="$why exit $rc, not 1;"
    [ "$(wc -l < "$TMP/case.err" | tr -d ' ')" = 1 ] || why="$why stderr is not one line;"
    case "$err" in *"$1"*) ;; *) why="$why stderr does not hold: $1;" ;; esac
  else
    [ "$rc" = 0 ] || why="$why exit $rc, not 0;"
    [ -z "$err" ] || why="$why stderr is not empty;"
  fi
  case "$out$err" in *Zq9*) why="$why it shows the token;" ;; esac
  if [ -z "$why" ]; then PASS=$((PASS + 1)); printf 'PASS  %s\n' "$label"
  else FAIL=$((FAIL + 1)); printf 'FAIL  %s\n      %s\n      stdout: %s\n      stderr: %s\n' "$label" "$why" "$out" "$err"; fi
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
  printf '{"decomposition_notes": "see %s", "goals": [{"title": "G", "type": "goal", "tasks": [{"title": "T", "type": "work", "acceptance_criteria": "a", "testing_strategy": {"unit_tests": ["a"]}, "security_considerations": ["None"], "pitfalls": ["a"], "patterns_to_follow": "a"}]}]}\n' "$2" > "$TMP/secret.json"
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
# leak_case <name> <batch> - the secret stands where another check's message would repeat it
leak_case() {
  local err rc
  printf '%s\n' "$2" > "$TMP/secret.json"
  err="$(cd "$SECRETS" && python3 "$VALIDATOR" "$TMP/secret.json" 2>&1)" && rc=0 || rc=$?
  if [ "$rc" = 1 ] && [[ "$err" == *"the value of API_KEY from .env"* ]] && [[ "$err" != *made-up-key-0001* ]]; then
    PASS=$((PASS + 1)); printf 'PASS  %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf 'FAIL  %s\n        exit %s: %s\n' "$1" "$rc" "$err"; fi
}
leak_case '(f) a secret as a stray root key is not printed' '{"made-up-key-0001": 1, "goals": []}'
leak_case '(f) a secret as the only root key is not printed' '{"made-up-key-0001": []}'
leak_case '(f) a secret as a goal'\''s type is not printed' '{"goals": [{"title": "G", "type": "made-up-key-0001", "tasks": []}]}'
leak_case '(f) a secret as a task'\''s type is not printed' '{"goals": [{"title": "G", "type": "goal", "tasks": [{"title": "T", "type": "made-up-key-0001"}]}]}'
leak_case '(f) a secret in a dependency is not printed' '{"goals": [{"title": "G", "type": "goal", "tasks": [{"title": "T", "type": "work", "dependencies": [["made-up-key-0001"]]}]}]}'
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

# --- length limits, root keys and warnings ---------------------------------

batch_case ok 'a batch with all five graded fields passes without a word' 'pass'
batch_case ok '(g) a goal'\''s title of 254 characters passes' 'g['\''title'\''] = '\''x'\'' * 254'
batch_case ok '(g) a goal'\''s title of 255 characters passes' 'g['\''title'\''] = '\''x'\'' * 255'
batch_case fails '(g) a goal'\''s title of 256 characters is refused' 'g['\''title'\''] = '\''x'\'' * 256' 'goals[0].title is 256 characters long — Stride takes at most 255 there and refuses the whole batch'
batch_case ok '(g) a task'\''s title of 254 characters passes' 't['\''title'\''] = '\''x'\'' * 254'
batch_case ok '(g) a task'\''s title of 255 characters passes' 't['\''title'\''] = '\''x'\'' * 255'
batch_case fails '(g) a task'\''s title of 256 characters is refused' 't['\''title'\''] = '\''x'\'' * 256' 'goals[0].tasks[0].title is 256 characters long — Stride takes at most 255 there and refuses the whole batch'
batch_case ok '(g) a security_considerations entry of 254 characters passes' 't['\''security_considerations'\''] = ['\''a'\'', '\''x'\'' * 254]'
batch_case ok '(g) a security_considerations entry of 255 characters passes' 't['\''security_considerations'\''] = ['\''a'\'', '\''x'\'' * 255]'
batch_case fails '(g) a security_considerations entry of 256 characters is refused' 't['\''security_considerations'\''] = ['\''a'\'', '\''x'\'' * 256]' 'goals[0].tasks[0].security_considerations[1] is 256 characters long — Stride takes at most 255 there and refuses the whole batch'
batch_case fails '(g) a goal'\''s own security_considerations entry of 256 characters is refused' 'g['\''security_considerations'\''] = ['\''x'\'' * 256]' 'goals[0].security_considerations[0] is 256 characters long — Stride takes at most 255 there and refuses the whole batch'
batch_case ok '(g) 255 accented characters pass' 't['\''title'\''] = chr(233) * 255'
batch_case ok '(g) 255 emoji pass' 't['\''title'\''] = chr(0x1F600) * 255'
batch_case fails '(g) 256 emoji are refused' 't['\''title'\''] = chr(0x1F600) * 256' 'goals[0].tasks[0].title is 256 characters long — Stride takes at most 255 there and refuses the whole batch'
batch_case ok '(g) security_considerations given as one long text is not measured letter by letter' 't['\''security_considerations'\''] = '\''x '\'' * 300'
batch_case ok '(g) pitfalls and key_files notes have no limit' 't['\''pitfalls'\''] = ['\''x'\'' * 900]; t['\''key_files'\''] = [{'\''file_path'\'': '\''a'\'', '\''note'\'': '\''x'\'' * 900, '\''position'\'': 0}]'
batch_case ok '(b) the audit keys alone beside goals pass' 'b['\''decomposition_notes'\''] = '\'''\'''
batch_case fails '(b) an unexpected key beside goals is refused and named' 'b['\''zebra'\''] = 1; b['\''agent'\''] = '\''x'\''' 'root has unexpected key(s) alongside '\''goals'\'': '\''agent'\'', '\''zebra'\'' —'
batch_case ok '(b) the agent'\''s name beside goals passes' 'b['\''agent_name'\''] = '\''Test Agent'\''; b['\''created_by_agent'\''] = '\''Test Agent'\'''
batch_case ok '(g) a created_by_agent of 254 characters passes' 'g['\''created_by_agent'\''] = '\''x'\'' * 254'
batch_case ok '(g) a created_by_agent of 255 characters passes' 'g['\''created_by_agent'\''] = '\''x'\'' * 255'
batch_case fails '(g) a created_by_agent of 256 characters is refused' 'g['\''created_by_agent'\''] = '\''x'\'' * 256' 'goals[0].created_by_agent is 256 characters long — Stride takes at most 255 there and refuses the whole batch'
batch_case ok '(g) an agent_name of 254 characters passes' 'b['\''agent_name'\''] = '\''x'\'' * 254'
batch_case ok '(g) an agent_name of 255 characters passes' 'b['\''agent_name'\''] = '\''x'\'' * 255'
batch_case fails '(g) an agent_name of 256 characters is refused' 'b['\''agent_name'\''] = '\''x'\'' * 256' 'agent_name is 256 characters long — Stride takes at most 255 there and refuses the whole batch'
batch_case fails '(b) an unexpected key shaped like a token is refused and not shown' 'b['\''stride_dev_Zq9madeup01'\''] = 1' 'alongside '\''goals'\'': <hidden: may be a key or token> —'
batch_case fails '(b) the same key in place of goals is not shown' 'del b['\''goals'\'']; b['\''stride_dev_Zq9madeup01'\''] = 1' 'saw unexpected key(s): <hidden: may be a key or token>)'
batch_case fails '(d) a task type shaped like a token is not shown' 't['\''type'\''] = '\''stride_dev_Zq9madeup01'\''' 'must be '\''work'\'' or '\''defect'\'', got <hidden: may be a key or token>'
batch_case fails '(d) a goal type shaped like a token is not shown' 'g['\''type'\''] = '\''stride_dev_Zq9madeup01'\''' 'got <hidden: may be a key or token>'
batch_case fails '(e) a dependency that holds a token is not shown' 't['\''dependencies'\''] = [{'\''a'\'': '\''Bearer Zq9madeup-01'\''}]' 'got <hidden: may be a key or token>'
batch_case fails '(d) a task type that is a list holding a Bearer value after a tab is not shown' 't['\''type'\''] = ['\''Bearer\tZq9madeup-01'\'']' 'must be '\''work'\'' or '\''defect'\'', got <hidden: may be a key or token>'
batch_case fails '(d) a goal type that is an object holding a Bearer value after a line break is not shown' 'g['\''type'\''] = {'\''a'\'': '\''Bearer\nZq9madeup-01'\''}' 'got <hidden: may be a key or token>'
batch_case fails '(e) a dependency that is a list holding a Bearer value after a tab is not shown' 't['\''dependencies'\''] = [['\''Bearer\tZq9madeup-01'\'']]' 'got <hidden: may be a key or token>'
batch_case fails '(e) a dependency with a key that is a Bearer value after a line break is not shown' 't['\''dependencies'\''] = [{'\''Bearer\nZq9madeup-01'\'': 1}]' 'got <hidden: may be a key or token>'
batch_case fails '(b) an unexpected key like another service'\''s key is not shown' 'b['\''sk-Zq9-made-up-01'\''] = 1' 'alongside '\''goals'\'': <hidden: may be a key or token> —'
batch_case fails '(d) a goal type like another service'\''s key is not shown' 'g['\''type'\''] = '\''sk-Zq9-made-up-01'\''' 'got <hidden: may be a key or token>'
batch_case fails '(d) a task type like another service'\''s key is not shown' 't['\''type'\''] = '\''sk-Zq9-made-up-01'\''' 'got <hidden: may be a key or token>'
batch_case fails '(e) a dependency that holds another service'\''s key is not shown' 't['\''dependencies'\''] = [{'\''sk-Zq9-made-up-01'\'': 1}]' 'got <hidden: may be a key or token>'
batch_case fails '(d) a task type of 11 characters with a digit is shown' 't['\''type'\''] = '\''user-story1'\''' 'got '\''user-story1'\'''
batch_case fails '(d) a task type of 12 characters with a digit is not shown' 't['\''type'\''] = '\''user-story12'\''' 'got <hidden: may be a key or token>'
batch_case fails '(d) a task type of 40 letters is shown' 't['\''type'\''] = '\''x'\'' * 40' 'got '\''xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'\'''
batch_case fails '(d) a task type of 41 letters is not shown' 't['\''type'\''] = '\''x'\'' * 41' 'got <hidden: may be a key or token>'
batch_case fails '(e) a dependency that is a fraction is shown' 't['\''dependencies'\''] = [1.5]' 'got 1.5'
batch_case warns 'a key like another service'\''s key is hidden in the warning' 't['\''sk-Zq9-made-up-01'\''] = '\''stride_dev_Zq9madeup01'\''' 'goals[0].tasks[0].<hidden key> is shaped like a key or token - take it out if it is one: the batch is committed, and everyone on the board can read it'
batch_case warns 'acceptance_criteria missing gives one warning' 'del t['\''acceptance_criteria'\'']' 'goals[0].tasks[0].acceptance_criteria is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'acceptance_criteria as an empty list gives one warning' 't['\''acceptance_criteria'\''] = []' 'goals[0].tasks[0].acceptance_criteria is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'acceptance_criteria as an empty object gives one warning' 't['\''acceptance_criteria'\''] = {}' 'goals[0].tasks[0].acceptance_criteria is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'acceptance_criteria of only spaces gives one warning' 't['\''acceptance_criteria'\''] = '\'' '\'' + chr(10) + chr(9)' 'goals[0].tasks[0].acceptance_criteria is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'testing_strategy missing gives one warning' 'del t['\''testing_strategy'\'']' 'goals[0].tasks[0].testing_strategy is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'testing_strategy as an empty list gives one warning' 't['\''testing_strategy'\''] = []' 'goals[0].tasks[0].testing_strategy is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'testing_strategy as an empty object gives one warning' 't['\''testing_strategy'\''] = {}' 'goals[0].tasks[0].testing_strategy is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'testing_strategy of only spaces gives one warning' 't['\''testing_strategy'\''] = '\'' '\'' + chr(10) + chr(9)' 'goals[0].tasks[0].testing_strategy is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'security_considerations missing gives one warning' 'del t['\''security_considerations'\'']' 'goals[0].tasks[0].security_considerations is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'security_considerations as an empty list gives one warning' 't['\''security_considerations'\''] = []' 'goals[0].tasks[0].security_considerations is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'security_considerations as an empty object gives one warning' 't['\''security_considerations'\''] = {}' 'goals[0].tasks[0].security_considerations is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'security_considerations of only spaces gives one warning' 't['\''security_considerations'\''] = '\'' '\'' + chr(10) + chr(9)' 'goals[0].tasks[0].security_considerations is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'pitfalls missing gives one warning' 'del t['\''pitfalls'\'']' 'goals[0].tasks[0].pitfalls is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'pitfalls as an empty list gives one warning' 't['\''pitfalls'\''] = []' 'goals[0].tasks[0].pitfalls is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'pitfalls as an empty object gives one warning' 't['\''pitfalls'\''] = {}' 'goals[0].tasks[0].pitfalls is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'pitfalls of only spaces gives one warning' 't['\''pitfalls'\''] = '\'' '\'' + chr(10) + chr(9)' 'goals[0].tasks[0].pitfalls is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'patterns_to_follow missing gives one warning' 'del t['\''patterns_to_follow'\'']' 'goals[0].tasks[0].patterns_to_follow is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'patterns_to_follow as an empty list gives one warning' 't['\''patterns_to_follow'\''] = []' 'goals[0].tasks[0].patterns_to_follow is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'patterns_to_follow as an empty object gives one warning' 't['\''patterns_to_follow'\''] = {}' 'goals[0].tasks[0].patterns_to_follow is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'patterns_to_follow of only spaces gives one warning' 't['\''patterns_to_follow'\''] = '\'' '\'' + chr(10) + chr(9)' 'goals[0].tasks[0].patterns_to_follow is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'a graded field of null gives one warning' 't['\''pitfalls'\''] = None' 'goals[0].tasks[0].pitfalls is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'a list of empty texts counts as empty' 't['\''pitfalls'\''] = ['\'''\'', '\'' '\'']' 'goals[0].tasks[0].pitfalls is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'a testing_strategy whose lists are all empty counts as empty' 't['\''testing_strategy'\''] = {'\''unit_tests'\'': [], '\''coverage_target'\'': '\'''\''}' 'goals[0].tasks[0].testing_strategy is missing or empty - Stride grades it when the task is reviewed'
batch_case ok 'a testing_strategy with one filled list is not empty' 't['\''testing_strategy'\''] = {'\''unit_tests'\'': [], '\''manual_tests'\'': ['\''Look'\'']}'
batch_case warns 'a task with only its title and type gives five warnings' 'g['\''tasks'\''] = [{'\''title'\'': '\''T'\'', '\''type'\'': '\''work'\''}]' 'goals[0].tasks[0].acceptance_criteria is missing or empty - Stride grades it when the task is reviewed' 'goals[0].tasks[0].testing_strategy is missing or empty - Stride grades it when the task is reviewed' 'goals[0].tasks[0].security_considerations is missing or empty - Stride grades it when the task is reviewed' 'goals[0].tasks[0].pitfalls is missing or empty - Stride grades it when the task is reviewed' 'goals[0].tasks[0].patterns_to_follow is missing or empty - Stride grades it when the task is reviewed'
batch_case warns 'the warning names the right goal and task' 'b['\''goals'\''].append({'\''title'\'': '\''H'\'', '\''type'\'': '\''goal'\'', '\''tasks'\'': [dict(t), dict(t, pitfalls=[])]})' 'goals[1].tasks[1].pitfalls is missing or empty - Stride grades it when the task is reviewed'
batch_case fails 'a batch that is refused gives no warning' 't['\''pitfalls'\''] = []; t['\''title'\''] = '\''x'\'' * 256' 'goals[0].tasks[0].title is 256 characters long — Stride takes at most 255 there and refuses the whole batch'
batch_case warns 'a text shaped like a Stride token gives a warning that names its place and not its value' 't['\''description'\''] = '\''use stride_dev_Zq9madeup01 here'\''' 'goals[0].tasks[0].description is shaped like a key or token - take it out if it is one: the batch is committed, and everyone on the board can read it'
batch_case warns 'a text shaped like a Bearer value gives a warning that names its place and not its value' 't['\''testing_strategy'\'']['\''unit_tests'\''].append('\''send bearer Zq9madeup-01'\'')' 'goals[0].tasks[0].testing_strategy.unit_tests[1] is shaped like a key or token - take it out if it is one: the batch is committed, and everyone on the board can read it'
batch_case warns 'a token in decomposition_notes gives a warning' 'b['\''decomposition_notes'\''] = '\''stride_dev_Zq9madeup01'\''' 'decomposition_notes is shaped like a key or token - take it out if it is one: the batch is committed, and everyone on the board can read it'
batch_case warns 'a key that is itself shaped like a token is hidden in the warning' 't['\''technical_details'\''] = {'\''stride_dev_Zq9madeup01'\'': {'\''a'\'': '\''Bearer Zq9madeup-01'\''}}' 'goals[0].tasks[0].technical_details.<hidden key> is shaped like a key or token - take it out if it is one: the batch is committed, and everyone on the board can read it' 'goals[0].tasks[0].technical_details.<hidden key>.a is shaped like a key or token - take it out if it is one: the batch is committed, and everyone on the board can read it'
batch_case warns 'a line break in a key cannot make a second line' 't['\''a'\'' + chr(10) + '\''b'\''] = '\''stride_dev_Zq9madeup01'\''' 'goals[0].tasks[0].a\nb is shaped like a key or token - take it out if it is one: the batch is committed, and everyone on the board can read it'
batch_case ok 'words that only look like the start of a token pass' 't['\''description'\''] = '\''Bearer authentication reads stride_dev_token_name from the bearer header'\'''

# --- the shipped batches and the command's table ----------------------------

for f in "$SCRIPT_DIR"/../fixtures/*-stride-batch.json; do
  label="fixture still validates, without a warning: $(basename "$f")"
  if out="$(python3 "$VALIDATOR" "$f" 2>&1)" && [ -z "$out" ]; then
    PASS=$(( PASS + 1 )); printf 'PASS  %s\n' "$label"
  else
    FAIL=$(( FAIL + 1 )); printf 'FAIL  %s\n      %s\n' "$label" "$out"
  fi
done

# An installed copy of lib/ has no commands/ of its own beside it.
COMMAND="$SCRIPT_DIR/../commands/stridify.md"
if [ -f "$COMMAND" ]; then
  label="the table in commands/stridify.md lists the validator's checks, in its order"
  in_validator="$(sed -n 's/^  \(([a-z])\) \([a-z_]*\) .*/\1 \2/p' "$VALIDATOR")"
  in_command="$(sed -n 's/^| \(([a-z])\) `\([a-z_]*\)` |.*/\1 \2/p' "$COMMAND")"
  if [ "$(printf '%s\n' "$in_validator" | wc -l | tr -d ' ')" = 7 ] && [ "$in_validator" = "$in_command" ]; then
    PASS=$(( PASS + 1 )); printf 'PASS  %s\n' "$label"
  else
    FAIL=$(( FAIL + 1 )); printf 'FAIL  %s\n      validator: %s\n      command:   %s\n' "$label" "$in_validator" "$in_command"
  fi
  label="commands/stridify.md says to show the warnings before the question, for a document and for --batch"
  if [ "$(grep -c 'warning:`.*word for word before the Step 8.5 question' "$COMMAND")" = 2 ]; then
    PASS=$(( PASS + 1 )); printf 'PASS  %s\n' "$label"
  else
    FAIL=$(( FAIL + 1 )); printf 'FAIL  %s\n' "$label"
  fi
fi

# --- summary --------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
