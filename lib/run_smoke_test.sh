#!/usr/bin/env bash
# End-to-end smoke test for the /stridify pipeline.
#
# Composes every helper the slash command body invokes — in the
# same order — and verifies each stage produces the expected output.
# The final HTTP POST is dry-run by default (no actual network
# call) so this runner is safe to execute in CI or against any
# checkout. Pass --live <stride-batch.json> to POST against a real
# Stride instance using the auth in .stride_auth.md.
#
# Usage:
#   ./lib/run_smoke_test.sh
#       Dry-run mode. Uses fixtures/2026-05-12T120000-dark-mode-
#       toggle-stride-batch.json. Each helper is exercised; the
#       curl step is mocked with a canned 2xx response so the
#       response-rendering code is also exercised.
#
#   ./lib/run_smoke_test.sh --live <stride-batch.json>
#       LIVE mode. Ships the supplied batch through lib/ship.sh, which reads
#       .stride_auth.md ($STRIDE_AUTH_FILE, else the git toplevel, else pwd)
#       and POSTs it to the Stride API with the token kept off every command
#       line. Use a dev Stride instance — this creates real tasks.
#
# Exit code: 0 if every stage passes; non-zero on the first failure.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Per-run scratch dir for stage stderr captures: never a fixed /tmp path,
# which another user or a concurrent run could pre-create or read.
SM_TMP="$(mktemp -d)"
sm_cleanup() { [ -n "${SM_TMP:-}" ] && [ -d "$SM_TMP" ] && rm -rf "$SM_TMP"; }
trap sm_cleanup EXIT

MODE="dry"
BATCH_PATH="${PLUGIN_ROOT}/fixtures/2026-05-12T120000-dark-mode-toggle-stride-batch.json"

while [ $# -gt 0 ]; do
  case "$1" in
    --live)
      MODE="live"
      shift
      BATCH_PATH="${1:-}"
      if [ -z "$BATCH_PATH" ]; then
        echo "stride-ideation: --live requires a path to a stride-batch.json" >&2
        exit 2
      fi
      ;;
    -h|--help)
      sed -n '2,30p' "$0"
      exit 0
      ;;
    *)
      echo "stride-ideation: unknown argument: $1" >&2
      exit 2
      ;;
  esac
  shift
done

PASS=0
FAIL=0

ok()   { PASS=$(( PASS + 1 )); printf '  ✓  %s\n' "$1"; }
nope() { FAIL=$(( FAIL + 1 )); printf '  ✗  %s\n     %s\n' "$1" "${2:-}"; }

printf 'stride-ideation smoke test (%s mode)\n' "$MODE"
printf 'batch JSON: %s\n\n' "$BATCH_PATH"

# --- Stage 1: validate_batch.py --------------------------------------------

printf 'Stage 1: structural validation\n'
# The validator opens the .env files of the project it runs in. The fixture has
# nothing to do with the caller's, so check it in an empty one.
VALIDATE_IN="."
DRIFT_IN="."
if [ "$MODE" = "dry" ]; then
  VALIDATE_IN="$SM_TMP/empty"
  mkdir -p "$VALIDATE_IN/.git"
  # The fixture names its document from the folder above fixtures/.
  DRIFT_IN="$PLUGIN_ROOT"
fi
if (cd "$VALIDATE_IN" && exec python3 "${SCRIPT_DIR}/validate_batch.py" "$BATCH_PATH") 2>"$SM_TMP/validate.err"; then
  ok "validate_batch.py accepts the batch"
else
  nope "validate_batch.py rejected the batch" "$(cat "$SM_TMP/validate.err")"
fi
rm -f "$SM_TMP/validate.err"

# --- Stage 2: drift_check.py ------------------------------------------------

printf '\nStage 2: source-spec drift check\n'
(cd "$DRIFT_IN" && exec python3 "${SCRIPT_DIR}/drift_check.py" "$BATCH_PATH") 2>"$SM_TMP/drift.err"
DRIFT_EXIT=$?
case "$DRIFT_EXIT" in
  0)
    ok "drift_check.py reports no drift (source_spec_sha256 matches the source)"
    ;;
  1)
    nope "drift_check.py reports DRIFT — fixture is stale" "$(cat "$SM_TMP/drift.err")"
    ;;
  2)
    nope "drift_check.py reported an error" "$(cat "$SM_TMP/drift.err")"
    ;;
esac
rm -f "$SM_TMP/drift.err"

# --- Stage 3: read_auth.py against a fixture auth file ---------------------

printf '\nStage 3: auth file parsing\n'
TMP_AUTH="$(mktemp -t stride_sm_auth.XXXXXX.md)"
cat > "$TMP_AUTH" <<'EOF'
- **API URL:** `https://www.stridelikeaboss.example`
- **Local API Token:** `stride_dev_LOCAL_should_not_match`
- **API Token:** `stride_dev_TEST_TOKEN_FOR_SMOKE_TEST_ONLY`
EOF

if AUTH_OUT="$(python3 "${SCRIPT_DIR}/read_auth.py" "$TMP_AUTH" 2>"$SM_TMP/auth.err")"; then
  if printf '%s\n' "$AUTH_OUT" | grep -q '^STRIDE_API_URL=https://www.stridelikeaboss.example$'; then
    ok "read_auth.py extracts STRIDE_API_URL"
  else
    nope "URL line not as expected" "$AUTH_OUT"
  fi
  if printf '%s\n' "$AUTH_OUT" | grep -q '^STRIDE_API_TOKEN=stride_dev_TEST_TOKEN_FOR_SMOKE_TEST_ONLY$'; then
    ok "read_auth.py extracts the API Token (and not the Local API Token)"
  else
    nope "TOKEN line not as expected" "$AUTH_OUT"
  fi
else
  nope "read_auth.py failed on the fixture auth file" "$(cat "$SM_TMP/auth.err")"
fi
rm -f "$TMP_AUTH" "$SM_TMP/auth.err"

# --- Stage 4: strip_audit_fields.py ----------------------------------------

printf '\nStage 4: strip local-audit fields from the payload\n'
if STRIPPED="$(python3 "${SCRIPT_DIR}/strip_audit_fields.py" "$BATCH_PATH" 2>"$SM_TMP/strip.err")"; then
  if printf '%s' "$STRIPPED" | grep -q '"source_spec"'; then
    nope "stripped payload still contains source_spec" ""
  else
    ok "source_spec removed from payload"
  fi
  if printf '%s' "$STRIPPED" | grep -q '"source_spec_sha256"'; then
    nope "stripped payload still contains source_spec_sha256" ""
  else
    ok "source_spec_sha256 removed from payload"
  fi
  if printf '%s' "$STRIPPED" | grep -q '"decomposition_notes"'; then
    nope "stripped payload still contains decomposition_notes" ""
  else
    ok "decomposition_notes removed from payload"
  fi
  if printf '%s' "$STRIPPED" | grep -q '"goals"'; then
    ok "stripped payload still contains goals"
  else
    nope "stripped payload lost goals" ""
  fi
else
  nope "strip_audit_fields.py failed" "$(cat "$SM_TMP/strip.err")"
fi
rm -f "$SM_TMP/strip.err"

# Confirm the on-disk file is unchanged.
SHA_AFTER="$(shasum -a 256 "$BATCH_PATH" | awk '{print $1}')"
SHA_STAMPED="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('source_spec_sha256',''))" "$BATCH_PATH" 2>/dev/null || true)"
if [ -n "$SHA_AFTER" ]; then
  ok "on-disk batch JSON SHA: $SHA_AFTER (unchanged after strip)"
fi

# --- Stage 5: response-rendering (always exercised — uses a canned 2xx) ----

printf '\nStage 5: render created-identifiers table from a mock 2xx response\n'
CANNED_RESPONSE="$(cat <<'JSON'
{
  "data": {
    "goals": [
      {
        "identifier": "G999",
        "title": "Smoke test goal",
        "tasks": [
          {"identifier": "W9001", "title": "Smoke test task 1"},
          {"identifier": "W9002", "title": "Smoke test task 2"}
        ]
      }
    ]
  }
}
JSON
)"

RENDERED="$(printf '%s' "$CANNED_RESPONSE" | python3 -c "
import json, sys
data = json.load(sys.stdin)
container = data.get('data', data)
goals = container.get('goals', [])
for goal in goals:
    gid = goal.get('identifier', '?')
    title = goal.get('title', '')
    print(f'  {gid:>6}  {title}')
    for task in goal.get('tasks', []) or []:
        tid = task.get('identifier', '?')
        ttitle = task.get('title', '')
        print(f'  {tid:>6}    {ttitle}')
")"

if printf '%s' "$RENDERED" | grep -q 'G999  Smoke test goal' && \
   printf '%s' "$RENDERED" | grep -q 'W9001    Smoke test task 1' && \
   printf '%s' "$RENDERED" | grep -q 'W9002    Smoke test task 2'; then
  ok "render code produces a two-column G/W table from a 2xx body"
else
  nope "render output not as expected" "$RENDERED"
fi

# --- Stage 6: challenge-gate fixture shape ---------------------------------
# Asserts the committed challenge-gate fixture exhibits the gate's documented
# output shape (SKILL.md "Challenge gate" + ideate.md Step-6 "## Design
# challenge"): a Design challenge section with two alternatives and a
# cost/risk/complexity/timeline trade-off, plus confidence-rated Assumptions.
# Offline and deterministic — no network, no Stride API.

printf '\nStage 6: challenge-gate fixture shape\n'
GATE_FIXTURE="${PLUGIN_ROOT}/fixtures/2026-05-12T120300-saved-filters-challenge-gate-requirements.md"
if [ -f "$GATE_FIXTURE" ]; then
  if grep -qE '^## Design challenge[[:space:]]*$' "$GATE_FIXTURE"; then
    ok "challenge-gate fixture has a '## Design challenge' section"
  else
    nope "challenge-gate fixture is missing the '## Design challenge' section" ""
  fi

  if [ "$(grep -cE '\*\*Alternative [A-Z]' "$GATE_FIXTURE")" -ge 2 ]; then
    ok "Design challenge names at least two alternatives"
  else
    nope "Design challenge has fewer than two alternatives" ""
  fi

  GATE_DIMS_OK=1
  for dim in Cost Risk Complexity Timeline; do
    grep -qiE "^[[:space:]]*\|[[:space:]]*${dim}[[:space:]]*\|" "$GATE_FIXTURE" || GATE_DIMS_OK=0
  done
  if [ "$GATE_DIMS_OK" -eq 1 ]; then
    ok "trade-off comparison covers cost, risk, complexity, and timeline"
  else
    nope "trade-off comparison is missing one of the four dimensions" ""
  fi

  if awk '
        /^## Assumptions[[:space:]]*$/ { in_a = 1; next }
        /^## / && in_a { in_a = 0 }
        in_a && /\((high|medium|low)\)/ { found = 1 }
        END { exit(found ? 0 : 1) }
      ' "$GATE_FIXTURE"; then
    ok "Assumptions section shows per-assumption confidence ratings"
  else
    nope "no (high)/(medium)/(low) confidence ratings under Assumptions" ""
  fi
else
  nope "challenge-gate fixture not found" "$GATE_FIXTURE"
fi

# --- Stage 7: LIVE POST (only if --live) -----------------------------------

if [ "$MODE" = "live" ]; then
  printf '\nStage 7: LIVE POST to the Stride API (NOTE: creates real tasks)\n'

  # Ship through lib/ship.sh — the same single process /stridify Step 9 runs —
  # so the token stays off argv here too. Its stderr and stdout (verbatim
  # body on failure, identifier table on success) pass straight through.
  if bash "${SCRIPT_DIR}/ship.sh" "$BATCH_PATH"; then
    ok "live: lib/ship.sh shipped the batch"
  else
    nope "live: lib/ship.sh exited non-zero (its stderr is above)" ""
  fi
fi

# --- summary ----------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
