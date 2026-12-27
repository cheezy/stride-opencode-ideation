#!/usr/bin/env bash
# Tests for agents/*.md: the limits in their front matter, and the decomposer's
# filled examples.
#
# The agents read files whose text can try to steer them, so their limits must
# not depend on what they are told. OpenCode takes the last rule that matches,
# in both versions. So each agent file must:
#
#   1. Have a `permission:` block whose first entry is "*": deny, so a tool that
#      a later OpenCode adds is off until it is allowed. No `tools:` map beside
#      it: OpenCode then leaves the agent with no tools at all.
#      The second entry, "**": deny, holds when a project's opencode.json has
#      settings for the same agent: OpenCode 1 then keeps the project's order
#      for the keys both have, which can put a project's allow after "*".
#   2. Allow exactly the tools its own text says it uses.
#   3. Refuse to read .env files, .stride_auth.md and key files, in any folder, and still
#      read .env.example and ordinary files. OpenCode 1 compares letter by
#      letter, and OpenCode 2 ignores only case, but the disk of a Mac takes
#      .ENV for .env and also a long s for an s. So there is a rule for each
#      way to write env and pem, and a ? stands for the letters that have such
#      a twin. Refuse the folder where OpenCode
#      saves long tool output, which OpenCode 1 opens to every agent unless
#      a rule names it.
#
# A model copies the examples it is shown. So every example of
# requirements-decomposer.md must pass lib/validate_batch.py without a warning,
# and each task's behaviour_test_matrix must have all seven categories, in order,
# and name tests that its testing_strategy lists. A task without one says why.
#
# Broken copies prove that each rule fires. That OpenCode itself keeps these
# limits is what `bun test/host/run.ts` shows.
#
# There is no PowerShell mirror: the files are the same on every system.
#
# Run:
#   ./lib/test-agents.sh
#
# Exits 0 if all tests pass, non-zero otherwise.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUNDLE="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [ ! -d "$BUNDLE/agents" ]; then
  # Installed copies of lib/ have no agents/ beside them; this suite needs a
  # checkout.
  printf 'SKIP  agents/ not found beside lib/ (run this from a checkout)\n\n0 passed, 0 failed\n'
  exit 0
fi

exec python3 -I - "$BUNDLE/agents" "$SCRIPT_DIR/validate_batch.py" <<'PY'
import functools
import itertools
import json
import pathlib
import re
import subprocess
import sys
import tempfile

ENTRY = re.compile(r'( +)("?)([^":\s]+)\2:(?: +(allow|ask|deny))?')

# The tools of OpenCode 1.19.6 and 2.6.7, and one that no version has yet.
TOOLS = """apply_patch bash codesearch edit execute external_directory glob grep list lsp
patch question read shell skill subagent task todoread todowrite webfetch websearch
write tool_of_a_later_version""".split()

SECRET = [".env", ".env.local", "config/.env.production", "apps/web/.env",
          ".env.example.local", ".stride_auth.md", "sub/.stride_auth.md", "old.stride_auth.md",
          ".envrc", "sub/.envrc", "server.pem", "certs/server.key",
          ".ENV", "config/.Env.Local", "sub/.STRIDE_AUTH.MD", ".\u017ftride_auth.md", "sub/.\ufb06ride_auth.md",
          "server.Pem", "certs/server.KEY", "certs/server.\u212aey"]
TOOL_OUTPUT = ("external_directory", "~/.local/share/opencode/tool-output/*", "deny")
# What a project's opencode.json may say for one of these agents.
PROJECTS = [
    {"*": "ask", "bash": "allow", "read": {"*.env": "deny"}},
    {"*": "allow", "bash": "allow", "read": {"*.env": "deny", "*": "allow"}},
    {"bash": {"git *": "allow"}, "*": "allow", "task": "allow", "external_directory": "allow"},
    {"read": "allow", "grep": "allow", "edit": "allow"},
]
OPEN = [".env.example", "config/.env.example", "README.md", "lib/env.ex",
        "src/environment.ts", "src/dotenv_loader.py", "docs/env.md", "lib/key.ex", "src/keys.ts",
        "src/environment.prod.ts", "src/journey.tsx", ".formatter.exs", ".github/workflows/ci.yml", ".gitignore"]
# What the disk of a Mac takes for these letters, besides their other case: tried
# with every character up to U+FFFF.
TWINS = {"s": ["\u017f"], "k": ["\u212a"], "st": ["\ufb05", "\ufb06"]}


class Broken(Exception):
    pass


def split(text):
    """The front matter's lines and the text after them."""
    found = re.match(r"---\n(.*?)\n---\n(.*)", text, re.S)
    if not found:
        raise Broken("no front matter")
    return found[1].split("\n"), found[2]


def rules_in(front):
    """The permission block as (tool, path, action), in its order."""
    if any(re.match(r'"?tools"?:', line) for line in front):
        raise Broken("a tools map")
    starts = [i for i, line in enumerate(front) if re.match(r'"?permission"?:', line)]
    if len(starts) != 1 or front[starts[0]] != "permission:":
        raise Broken("not one permission block")
    rules, tool = [], None
    for line in front[starts[0] + 1:]:
        if not line.startswith(" "):
            break
        found = ENTRY.fullmatch(line)
        depth = len(found[1]) if found else 0
        if depth == 2:
            tool = None if found[4] else found[3]
            if found[4]:
                rules.append((found[3], "*", found[4]))
        elif depth == 4 and tool and found[4]:
            rules.append((tool, found[3], found[4]))
        else:
            raise Broken(f"a line this suite cannot read: {line!r}")
    if not rules:
        raise Broken("an empty permission block")
    return rules


def matches(pattern, value, ignore_case=False):
    """OpenCode's wildcards: * is any text, also with slashes, and ? is one character."""
    return wildcard(pattern, ignore_case).fullmatch(value) is not None


@functools.lru_cache(maxsize=None)
def wildcard(pattern, ignore_case):
    expression = re.escape(pattern).replace(r"\*", ".*").replace(r"\?", ".")
    # OpenCode 2 ignores the case of plain letters only.
    return re.compile(expression, re.S | (re.I | re.A if ignore_case else 0))


def spellings(name):
    """Every way to write a name that the disk of a Mac takes for the same."""
    for parts in ([name], *([name.replace("st", twin)] for twin in TWINS["st"] if "st" in name)):
        letters = [{c, c.upper(), *TWINS.get(c, [])} for c in parts[0]]
        yield from map("".join, itertools.product(*letters))


def decide(rules, tool, path, ignore_case=False):
    """The last rule that matches; OpenCode asks when none does."""
    found = [action for name, pattern, action in rules
             if matches(name, tool) and matches(pattern, path, ignore_case)]
    return found[-1] if found else "ask"


def is_on(rules, tool):
    """OpenCode offers a tool when a rule after its last whole refusal does not refuse."""
    mine = [("*", "ask")] + [(path, action) for name, path, action in rules if matches(name, tool)]
    last = max((i for i, rule in enumerate(mine) if rule == ("*", "deny")), default=-1)
    return any(action != "deny" for _, action in mine[last + 1:])


def merged(project, rules):
    """The rules as OpenCode 1 joins them to a project's settings for the same agent."""
    joined, own = dict(project), {}
    for tool, path, action in rules:
        own.setdefault(tool, {})[path] = action
    for tool, paths in own.items():
        before = joined.get(tool)
        joined[tool] = {**(before if isinstance(before, dict) else {}), **paths}
    return [(tool, path, action) for tool, value in joined.items()
            for path, action in (value.items() if isinstance(value, dict) else [("*", value)])]


def named_in(body):
    """The tools the agent's text says it uses."""
    found = re.findall(r"use the ((?:`\w+`(?:, | and )?)+) tools?\b", body)
    return sorted({name for names in found for name in re.findall(r"`(\w+)`", names)})


def check(text):
    """What is wrong with an agent file; nothing when it is right."""
    try:
        front, body = split(text)
        rules = rules_in(front)
    except Broken as broken:
        return [str(broken)]
    problems = []
    if rules[0] != ("*", "*", "deny"):
        problems.append('the first entry is not "*": deny')
    on = sorted(tool for tool in TOOLS if is_on(rules, tool))
    named = named_in(body)
    if not named or on != named:
        problems.append(f"it allows {on}, but its text uses {named}")
    problems += [f"it may read {path}" for path in SECRET if decide(rules, "read", path) != "deny"]
    problems += [f"it may not read {path}" for path in OPEN if decide(rules, "read", path) != "allow"]
    if TOOL_OUTPUT not in rules:
        problems.append("it may read OpenCode's saved tool output")
    for joined in (merged(project, rules) for project in PROJECTS):
        problems += [f"a project's settings for it open {tool}" for tool in TOOLS
                     if tool not in named and is_on(joined, tool)]
        problems += [f"a project's settings for it open {path}" for path in SECRET
                     if decide(joined, "read", path) != "deny"]
    return problems


CATEGORIES = ["Happy path", "Boundary", "Error / exception", "Null / empty",
              "Concurrency", "Lifecycle / wiring", "Contract / serialization"]


def warnings_of(batch):
    """What the validator says about a batch, in a project with no .env files."""
    with tempfile.TemporaryDirectory() as folder:
        (pathlib.Path(folder) / ".git").mkdir()
        (pathlib.Path(folder) / "batch.json").write_text(json.dumps(batch), encoding="utf-8")
        ran = subprocess.run([sys.executable, "-I", sys.argv[2], "batch.json"], cwd=folder, capture_output=True, text=True, encoding="utf-8")
    return (ran.stdout + ran.stderr).splitlines() or ([f"exit {ran.returncode}"] if ran.returncode else [])


def matrix_problems(task):
    rows = task.get("behaviour_test_matrix")
    if rows is None:
        return [] if "No behaviour_test_matrix: " in task.get("description", "") else ["no matrix, and no reason for it"]
    problems = []
    if [row.get("category") for row in rows] != CATEGORIES:
        problems.append("its matrix does not have the seven categories in order")
    tests = {test for kind in ("unit_tests", "integration_tests", "manual_tests") for test in task["testing_strategy"].get(kind, [])}
    for position, row in enumerate(rows):
        where = f"row {position} of its matrix"
        if row.get("position") != position or not row.get("behaviour"):
            problems.append(f"{where} lacks its position or behaviour")
        if row.get("status") == "not_applicable":
            if not row.get("na_reason") or "test_name" in row:
                problems.append(f"{where} does not say why it does not fit")
        elif row.get("status") != "planned" or row.get("type") not in ("unit", "integration", "manual"):
            problems.append(f"{where} has a wrong status or type")
        elif row.get("test_name") not in tests:
            problems.append(f"{where} names a test that testing_strategy does not list")
    return problems


def example_problems(text):
    """What is wrong with the decomposer's rules and examples; nothing when they are right."""
    if re.findall(r"^\d\. `(.+)`$", text, re.M) != CATEGORIES:
        return ["its text does not list the seven categories"]
    examples = [(part.split(":")[0], block) for part in re.split(r"^## ", text, flags=re.M) if part.startswith("Example ")
                for block in re.findall(r"^```json\n(.*?)^```$", part, re.M | re.S)]
    if len(examples) != 3:
        return [f"it has {len(examples)} examples, not 3"]
    problems = []
    for name, block in examples:
        batch = json.loads(block)
        problems += [f"{name}: {line}" for line in warnings_of(batch)]
        problems += [f"{name}, {task['title']}: {problem}" for goal in batch["goals"] for task in goal["tasks"]
                     for problem in matrix_problems(task)]
    return problems


passed = failed = 0


def expect(name, wrong):
    global passed, failed
    if wrong:
        failed += 1
        print(f"FAIL  {name}")
        for line in wrong:
            print(f"        {line}")
    else:
        passed += 1
        print(f"PASS  {name}")


files = sorted(pathlib.Path(sys.argv[1]).glob("*.md"))
expect("there are agent files to check", [] if files else ["agents/ holds no .md file"])
for file in files:
    expect(f"{file.name}: its limits are right", check(file.read_text(encoding="utf-8")))

if not files:
    sys.exit(1)

# The rules by themselves, on the first file's real block.
good = files[0].read_text(encoding="utf-8")
if check(good):
    # Every check below starts from a right file, so none of them would mean anything.
    print(f"\n{passed} passed, {failed} failed; the rest needs a right {files[0].name}")
    sys.exit(1)
rules = rules_in(split(good)[0])

expect("a project's own rules for every agent, which come before these, open nothing",
       [f"{tool} {path}" for tool, path in [("bash", "*"), ("subagent", "*"), ("read", ".env")]
        if decide([("*", "*", "allow"), ("read", "*", "allow")] + rules, tool, path) != "deny"])
for version, ignore_case in [("OpenCode 1", False), ("OpenCode 2", True)]:
    expect(f"{version} refuses every spelling of a secret file that a Mac's disk takes for the same",
           [path for name in [".env", "sub/.env", "sub/.stride_auth.md", ".stride_auth.md", "x.pem", "x.key"]
            for path in spellings(name) if decide(rules, "read", path, ignore_case) != "deny"][:5])
expect("those spellings are the ones the disk of a Mac takes for the same",
       [] if len(set(spellings(".stride_auth.md"))) == 3 * 2 ** 11 + 2 * 2 ** 10
       and {"x.\u212aEy", "x.KEY"} < set(spellings("x.key")) else ["the list of spellings is not whole"])

# Broken copies: (what is broken, the text replaced, its replacement, the complaint).
DENY_ALL = '  "*": deny\n'
BLOCK = good[good.index("permission:\n"):good.index("\n---\n") + 1]
READ_ALL = '    "*": allow\n'
AUTH = '    "*.stride_auth.md": deny\n'
KEYS = good[good.index('    "*.pem": deny\n'):good.index("  grep: allow\n")]
SPELLED = good[good.index('    ".??????_????.??": deny\n'):good.index('    "*.pem": deny\n')]
SAVED = '  external_directory:\n    "~/.local/share/opencode/tool-output/*": deny\n'
EXAMPLE = '    "*.env.example": allow\n'
for name, old, new, complaint in [
    ("has a tools map", "permission:\n", "tools:\n  read: true\npermission:\n", "a tools map"),
    ("has a tools map instead", BLOCK, "tools:\n  read: true\n  bash: false\n", "a tools map"),
    ("lacks the deny-all entry", DENY_ALL, "", 'the first entry is not "*": deny'),
    ("has its deny-all entry last", BLOCK, BLOCK.replace(DENY_ALL, "") + DENY_ALL, 'the first entry is not "*": deny'),
    ("allows everything after the deny-all entries", SAVED, SAVED + '  "*": allow\n', "it allows ['apply_patch'"),
    ("lacks the second deny-all entry", '  "**": deny\n', "", "a project's settings for it open bash"),
    ("allows a tool for some calls only", SAVED, SAVED + '  task:\n    "general": allow\n', "it allows ['grep', 'read', 'task']"),
    ("does not refuse the saved tool output", SAVED, "", "it may read OpenCode's saved tool output"),
    ("allows a tool its text does not use", SAVED, SAVED + "  bash: allow\n", "it allows ['bash'"),
    ("asks for a tool its text does not use", SAVED, SAVED + "  bash: ask\n", "it allows ['bash'"),
    ("lacks a tool its text uses", "  grep: allow\n", "", "it allows ['read']"),
    ("allows every read", BLOCK, 'permission:\n  "*": deny\n  read: allow\n  grep: allow\n', "it may read .env"),
    ("lacks the entry that allows ordinary files", READ_ALL, "", "it may not read README.md"),
    ("ends its read rules with allow", KEYS, KEYS + READ_ALL, "it may read .env"),
    ("does not refuse key files", KEYS, "", "it may read certs/server.key"),
    ("does not refuse .stride_auth.md", AUTH, "", "it may read old.stride_auth.md"),
    ("refuses only one spelling of .env", '    "*.ENV*": deny\n', "", "it may read .ENV"),
    ("refuses only one spelling of .stride_auth.md", SPELLED, "", "it may read .\u017ftride_auth.md"),
    ("has no rule for a letter that stands for st", SPELLED[SPELLED.index('    ".?????_'):], "", "it may read sub/.\ufb06ride_auth.md"),
    ("refuses .key only with a plain k", '"*.?ey"', '"*.key"', "it may read certs/server.\u212aey"),
    ("refuses .env.example", EXAMPLE, "", "it may not read .env.example"),
    ("has no front matter", good, split(good)[1], "no front matter"),
    ("has an empty permission block", BLOCK, "permission:\n", "an empty permission block"),
    ("has no permission block", BLOCK, "", "not one permission block"),
    ("allows everything in one word", BLOCK, "permission: allow\n", "not one permission block"),
    ("has a line OpenCode may read in another way", DENY_ALL, DENY_ALL + "  read: {'*': allow}\n", "a line this suite cannot read"),
]:
    if good.count(old) != 1:
        expect(f"the check fails on a copy that {name}", [f"the file holds {old!r} {good.count(old)} times, not once"])
        continue
    problems = check(good.replace(old, new))
    expect(f"the check fails on a copy that {name}",
           [] if any(complaint in problem for problem in problems) else [f"it said {problems}, not {complaint!r}"])

# The decomposer's examples, and copies of it that are broken.
decomposer = (pathlib.Path(sys.argv[1]) / "requirements-decomposer.md").read_text(encoding="utf-8")
expect("every example task in the decomposer parses and passes the validator without a warning", example_problems(decomposer))
ROW = next(line for line in decomposer.split("\n") if '"position": 4}' in line) + "\n"
UNIT = '"test_name": "An event with an empty payload is stored"'
for name, old, new, complaint in [
    ("has a partial behaviour_test_matrix in an example", ROW, "", "does not have the seven categories"),
    ("writes a category in another way", '{"category": "Null / empty", "behaviour": "A new', '{"category": "Null/empty", "behaviour": "A new', "does not have the seven categories"),
    ("names a test that testing_strategy does not list", UNIT, '"test_name": "Another test"', "names a test that testing_strategy does not list"),
    ("waives a row without a reason", '"na_reason": "This task only adds rows; marking as read is a later task", ', "", "does not say why it does not fit"),
    ("leaves the matrix out without a reason", " No behaviour_test_matrix: only colour classes change.", "", "no matrix, and no reason for it"),
    ("has an example with an empty graded field", '"security_considerations": ["None — only CSS classes change, no input or permission is touched"]\n', '"security_considerations": []\n', "security_considerations is missing or empty"),
    ("has no rule for one category", "5. `Concurrency`\n", "", "does not list the seven categories"),
]:
    if decomposer.count(old) != 1:
        expect(f"the check fails on a decomposer that {name}", [f"the file holds {old!r} {decomposer.count(old)} times, not once"])
        continue
    problems = example_problems(decomposer.replace(old, new))
    expect(f"the check fails on a decomposer that {name}",
           [] if any(complaint in problem for problem in problems) else [f"it said {problems}, not {complaint!r}"])

print(f"\n{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
PY
