#!/usr/bin/env bash
# Tests for the limits in the front matter of agents/*.md.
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
#   3. Refuse to read .env files and .stride_auth.md, in any folder, and still
#      read .env.example and ordinary files. Refuse the folder where OpenCode
#      saves long tool output, which OpenCode 1 opens to every agent unless
#      a rule names it.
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

exec python3 -I - "$BUNDLE/agents" <<'PY'
import pathlib
import re
import sys

ENTRY = re.compile(r'( +)("?)([^":\s]+)\2:(?: +(allow|ask|deny))?')

# The tools of OpenCode 1.19.6 and 2.6.7, and one that no version has yet.
TOOLS = """apply_patch bash codesearch edit execute external_directory glob grep list lsp
patch question read shell skill subagent task todoread todowrite webfetch websearch
write tool_of_a_later_version""".split()

SECRET = [".env", ".env.local", "config/.env.production", "apps/web/.env",
          ".env.example.local", ".stride_auth.md", "sub/.stride_auth.md"]
TOOL_OUTPUT = ("external_directory", "~/.local/share/opencode/tool-output/*", "deny")
# What a project's opencode.json may say for one of these agents.
PROJECTS = [
    {"*": "ask", "bash": "allow", "read": {"*.env": "deny"}},
    {"*": "allow", "bash": "allow", "read": {"*.env": "deny", "*": "allow"}},
    {"bash": {"git *": "allow"}, "*": "allow", "task": "allow", "external_directory": "allow"},
    {"read": "allow", "grep": "allow", "edit": "allow"},
]
OPEN = [".env.example", "config/.env.example", "README.md", "lib/env.ex",
        "src/environment.ts", "src/dotenv_loader.py", "docs/env.md"]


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
    expression = re.escape(pattern).replace(r"\*", ".*").replace(r"\?", ".")
    return re.fullmatch(expression, value, re.S | (re.I if ignore_case else 0)) is not None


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
expect("an upper-case secret file is refused where OpenCode ignores case, as OpenCode 2 does on a Mac",
       [path for path in [".ENV", "config/.Env.Local", "sub/.STRIDE_AUTH.md"]
        if decide(rules, "read", path, ignore_case=True) != "deny"])
expect("an upper-case secret file is not covered where it does not, as in OpenCode 1; README.md says so",
       [path for path in [".ENV", "sub/.STRIDE_AUTH.md"] if decide(rules, "read", path) != "allow"])

# Broken copies: (what is broken, the text replaced, its replacement, the complaint).
DENY_ALL = '  "*": deny\n'
BLOCK = good[good.index("permission:\n"):good.index("\n---\n") + 1]
READ_ALL = '    "*": allow\n'
AUTH = '    "*.stride_auth.md": deny\n'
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
    ("allows every read after the secret files", READ_ALL, "", "it may not read README.md"),
    ("ends its read rules with allow", AUTH, AUTH + READ_ALL, "it may read .env"),
    ("does not refuse .stride_auth.md", AUTH, "", "it may read .stride_auth.md"),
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

print(f"\n{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
PY
