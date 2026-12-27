#!/usr/bin/env bash
# Tests for what a release says of itself: the versions in CHANGELOG.md and in
# every file that states one, and the README's commands, which people paste.
#
# Run:
#   ./lib/test-release.sh
#
# Exits 0 if all tests pass, non-zero otherwise. Every check also runs on
# broken copies, which it must refuse.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUNDLE="$(cd "${SCRIPT_DIR}/.." && pwd)"

exec python3 -I - "$BUNDLE" <<'PY'
import re
import sys
from pathlib import Path

BUNDLE = Path(sys.argv[1])
CHANGELOG = (BUNDLE / "CHANGELOG.md").read_text(encoding="utf-8")
README = (BUNDLE / "README.md").read_text(encoding="utf-8")
HEADING = re.compile(r"^## \[(\d+)\.(\d+)\.(\d+)\] - \d{4}-\d{2}-\d{2}$")
# What states the version of this bundle: a tag to clone, or a "version" field.
STATED = re.compile(r"""(?:--branch\s+v|\bversion["']?\s*[:=]\s*["']?v?)(\d+\.\d+\.\d+)""")
passed = failed = 0


def check(name, problems):
    global passed, failed
    if problems:
        failed += 1
        print(f"FAIL  {name}")
        for problem in problems:
            print(f"      {problem}")
    else:
        passed += 1
        print(f"PASS  {name}")


def refuses(name, problems):
    check(f"refuses: {name}", [] if problems else ["the broken copy passed"])


def versions(changelog):
    return [tuple(map(int, m.groups())) for m in map(HEADING.match, changelog.split("\n")) if m]


def heading_problems(changelog):
    headings = [line for line in changelog.split("\n") if line.startswith("## ")]
    found = versions(changelog)
    bad = [f"not a version with a date: {h}" for i, h in enumerate(headings)
           if not HEADING.match(h) and not (i == 0 and h == "## [Unreleased]")]
    if not found:
        bad.append("no version heading")
    if found != sorted(set(found), reverse=True):
        bad.append("the versions are not in order, newest first, each once")
    return bad


def link_problems(changelog):
    """A changelog that keeps link lines has one for every version heading."""
    links = set(re.findall(r"^\[(\d+\.\d+\.\d+)\]: \S+$", changelog, re.M))
    if not links:
        return []
    return [f"no link line for {v}" for v in (".".join(map(str, n)) for n in versions(changelog)) if v not in links]


def stated_problems(changelog, files):
    newest = ".".join(map(str, versions(changelog)[0]))
    return [f"{name} states {v}, the changelog {newest}" for name, text in files for v in STATED.findall(text) if v != newest]


def paste_problems(readme):
    """zsh runs a comment typed at its prompt as a command, so a quote in one swallows the lines after it."""
    bad = []
    for block in re.finditer(r"^( *)```bash\n(.*?)^\1```", readme, re.S | re.M):
        for line in block[2].split("\n"):
            if re.search(r"(?:^|\s)#", line):
                bad.append(f"a comment in a block that people paste: {line.strip()}")
    return bad


# test/host names the versions of OpenCode, and the changelog names older ones.
SKIPPED = {"CHANGELOG.md", "test-release.sh"}
files = []
for path in sorted(BUNDLE.rglob("*")):
    parts = path.relative_to(BUNDLE).parts
    if path.name in SKIPPED or not path.is_file() or path.is_symlink():
        continue
    if parts[0] in {".git", "test", "node_modules"} or "__pycache__" in parts or path.name == ".stride_auth.md" or ".env" in path.name:
        continue
    try:
        files.append(("/".join(parts), path.read_text(encoding="utf-8")))
    except UnicodeDecodeError:
        pass
newest = ".".join(map(str, versions(CHANGELOG)[0])) if versions(CHANGELOG) else ""

check("changelog: every heading is a version with a date, newest first", heading_problems(CHANGELOG))
check("changelog: every version heading has a link line, where the file keeps them", link_problems(CHANGELOG))
check("version: every file that states one states the newest", stated_problems(CHANGELOG, files))
check("version: the files that are looked at include the README and the installers",
      [f"{n} is not among them" for n in ("README.md", "install.sh", "install.ps1") if n not in dict(files)])
check("README: its shell blocks can be pasted into zsh", paste_problems(README))
check("README: it has shell blocks", [] if "```bash\n" in README else ["none found"])

first = f"## [{newest}]"
refuses("a heading without a date", heading_problems(re.sub(r"^(## \[\S+\]) - .*$", r"\1", CHANGELOG, count=1, flags=re.M)))
refuses("the newest version below an older one", heading_problems(CHANGELOG.replace(first, "## [0.0.1]", 1)))
refuses("a version twice", heading_problems(CHANGELOG + f"\n{first} - 2026-01-01\n"))
refuses("a changelog without a version", heading_problems("# Changelog\n"))
refuses("Unreleased below a version", heading_problems(CHANGELOG + "\n## [Unreleased]\n"))
check("allows: an Unreleased section on top", heading_problems("## [Unreleased]\n\n## [1.0.0] - 2026-01-01\n"))
refuses("link lines without the newest version", link_problems(CHANGELOG + "\n[0.5.0]: https://example.com/0.5.0\n"))
check("allows: a link line for every version",
      link_problems("## [1.0.0] - 2026-01-01\n\n[1.0.0]: https://example.com/1.0.0\n"))
for text in ("git clone --depth 1 --branch v0.0.1 x", '{"version": "0.0.1"}', "version: 0.0.1", 'VERSION="0.0.1"'.lower()):
    refuses(f"an older version as {text}", stated_problems(CHANGELOG, [("file", text)]))
check("allows: the placeholder in the README and another program's version",
      stated_problems(CHANGELOG, [("file", "--branch v<version>\nOpenCode 1.19.6")]))
refuses("a comment with an apostrophe", paste_problems("```bash\n# the project's root\nls\n```\n"))
refuses("a comment after a command", paste_problems("```bash\nls   # here\n```\n"))
refuses("a comment in an indented block", paste_problems("- x\n\n  ```bash\n  # here\n  ls\n  ```\n"))
check("allows: a number sign inside a word", paste_problems("```bash\nopen x#install\n```\n"))
check("allows: a comment in a block of another language", paste_problems("```yaml\n# here\n```\n"))

print(f"\n{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
PY
