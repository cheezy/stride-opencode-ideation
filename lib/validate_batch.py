#!/usr/bin/env python3
"""Validate a Stride batch JSON document produced by /stridify.

Usage:
    python3 lib/validate_batch.py <path-to-stride-batch.json>

Exits 0 with no output on success.
Exits 1 on the first violation, printing a single line of the form:

    stride-ideation: <error message naming the failing JSON path>

The named error variants:

  (a) parse_error           - input is not valid JSON
  (b) wrong_root_key        - root has 'tasks' (instead of, or alongside,
                              'goals') or any key other than 'goals'
  (c) empty_goals           - 'goals' is missing, not an array, or empty
  (d) goal_missing_field    - a goal entry lacks title, type, or tasks, or a
                              task is not an object with a non-empty string
                              title and a type of 'work' or 'defect'
  (e) bad_dependency_index  - a task's dependencies[] index references an
                              array slot that does not exist OR points to a
                              task at or after the referencing task's own
                              position (forward reference)
  (f) secret_in_batch       - a string holds the value of a key, token or
                              password from one of the project's .env files,
                              word for word. Values under 12 characters or
                              with a space are not looked for, and folders
                              of installed packages are skipped.
                              An agent's search can return such a line, and
                              the batch is committed and sent to Stride. The
                              message names the key and the file, not the
                              value. The Stride token is ship.sh's own check.

The validator does NOT enforce per-task Stride-API field shapes
(pitfalls-as-array-of-strings, verification_steps-as-objects, etc.). Those
are the decomposer agent's responsibility; /stridify's Step 9 POST surfaces the API's own
error if anything slips through.
"""

import json
import os
import re
import sys
from typing import Any, Iterator

# Folders that hold other people's files.
SKIPPED_DIRS = {".git", "node_modules", "deps", "_build", "vendor", "venv", ".venv"}
ENV_LINE = re.compile(r"\s*(?:export\s+)?([A-Za-z_][\w.]*)\s*[=:]\s*(.*?)\s*")
# A word that ends a part of the name, also with an s or a number: API_KEY,
# API_KEYS, TOKEN2 and SECRET_KEY_BASE, not KEYBOARD or AUTH_PROVIDER.
SECRET_NAME = re.compile(r"(?:key|token|secret|pass|passwd|password|passphrase|pwd|credential)s?\d*(?=[_.]|$)|auth\d*$", re.I)
URL_WITH_PASSWORD = re.compile(r"\w+://[^/\s@]*:([^/\s@]+)@")
SHORTEST = 12


def fail(message: str) -> "None":
    sys.stderr.write(f"stride-ideation: {message}\n")
    sys.exit(1)


def env_files() -> "Iterator[str]":
    """The .env files of this project, which the agents' `read` refuses."""
    root = os.getcwd()
    while not os.path.exists(os.path.join(root, ".git")):
        above = os.path.dirname(root)
        if above == root:
            root = os.getcwd()
            break
        root = above
    for folder, folders, names in os.walk(root):
        folders[:] = sorted(set(folders) - SKIPPED_DIRS)
        for name in sorted(names):
            low = name.lower()
            if (low.endswith((".env", ".envrc")) or ".env." in low) and not low.endswith(".env.example"):
                yield os.path.relpath(os.path.join(folder, name))


def secrets_in(path: str) -> "Iterator[tuple[str, str]]":
    """Each (name, value) of an .env file that looks like a secret."""
    if not os.path.isfile(path):
        return
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fp:
            lines = fp.read().splitlines()
    except OSError as exc:
        fail(f"could not check that the batch holds no secret from {path}: {exc.strerror}")
    for line in lines:
        found = ENV_LINE.fullmatch(line)
        if not found:
            continue
        name, value = found.groups()
        quoted = re.match(r"""(["'])(.*?)\1""", value)
        value = quoted[2] if quoted else re.split(r"\s+#", value)[0]
        url = URL_WITH_PASSWORD.match(value)
        if url:
            yield name, value
            if len(url[1]) >= SHORTEST:
                yield name, url[1]
        elif SECRET_NAME.search(name) and len(value) >= SHORTEST and "://" not in value and not re.search(r"\s", value):
            yield name, value


def strings_in(value: Any) -> "Iterator[str]":
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for key, item in value.items():
            yield key
            yield from strings_in(item)
    elif isinstance(value, list):
        for item in value:
            yield from strings_in(item)


def validate(path: str) -> "None":
    try:
        with open(path, "r", encoding="utf-8") as fp:
            text = fp.read()
    except OSError as exc:
        fail(f"could not read {path}: {exc}")

    # (a) parse_error
    try:
        doc = json.loads(text)
    except json.JSONDecodeError as exc:
        fail(
            f"JSON parse failed at line {exc.lineno} col {exc.colno} "
            f"(char {exc.pos}): {exc.msg}"
        )

    if not isinstance(doc, dict):
        fail(
            f"top-level JSON value must be an object, got {type(doc).__name__}"
        )

    # (b) wrong_root_key
    if "goals" not in doc:
        if "tasks" in doc:
            fail(
                "root key 'tasks' is the most common batch-API mistake — "
                "Stride's POST /api/tasks/batch requires root key 'goals'. "
                "Rename 'tasks' to 'goals' at the JSON root and retry."
            )
        # Surface whatever non-'goals' key the agent picked instead.
        unexpected = [k for k in doc.keys() if k not in (
            "source_spec",
            "source_spec_sha256",
            "decomposition_notes",
        )]
        if unexpected:
            fail(
                f"root object is missing the required 'goals' array "
                f"(saw unexpected key(s): {sorted(unexpected)})"
            )
        fail("root object is missing the required 'goals' array")

    if "tasks" in doc:
        fail(
            "root has a stray 'tasks' key alongside 'goals' — Stride's "
            "POST /api/tasks/batch reads only 'goals', so those tasks would be "
            "silently dropped. Move them into a goal's 'tasks' array or remove "
            "the root 'tasks' key."
        )

    # (c) empty_goals
    goals = doc["goals"]
    if not isinstance(goals, list):
        fail(
            f"root.goals must be an array, got {type(goals).__name__}"
        )
    if len(goals) == 0:
        fail(
            "root.goals is an empty array — the decomposer returned no goals; "
            "check the requirements doc for under-specification"
        )

    # (d) goal_missing_field
    for goal_idx, goal in enumerate(goals):
        if not isinstance(goal, dict):
            fail(
                f"goals[{goal_idx}] must be an object, "
                f"got {type(goal).__name__}"
            )
        for required in ("title", "type", "tasks"):
            if required not in goal:
                fail(
                    f"goals[{goal_idx}] is missing required field '{required}'"
                )
        if not isinstance(goal["title"], str) or not goal["title"].strip():
            fail(f"goals[{goal_idx}].title must be a non-empty string")
        if goal["type"] != "goal":
            fail(
                f"goals[{goal_idx}].type must be 'goal', "
                f"got {goal['type']!r}"
            )
        if not isinstance(goal["tasks"], list):
            fail(
                f"goals[{goal_idx}].tasks must be an array, "
                f"got {type(goal['tasks']).__name__}"
            )
        if len(goal["tasks"]) == 0:
            fail(
                f"goals[{goal_idx}].tasks is empty — every goal must "
                f"own at least one task"
            )

        for task_idx, task in enumerate(goal["tasks"]):
            where = f"goals[{goal_idx}].tasks[{task_idx}]"
            # (d) goal_missing_field, task level
            if not isinstance(task, dict):
                fail(f"{where} must be an object, got {type(task).__name__}")
            for required in ("title", "type"):
                if required not in task:
                    fail(f"{where} is missing required field '{required}'")
            if not isinstance(task["title"], str) or not task["title"].strip():
                fail(f"{where}.title must be a non-empty string")
            if task["type"] == "goal":
                fail(
                    f"{where}.type is 'goal' — a goal's tasks must be 'work' or "
                    f"'defect'; goals nest only one level deep"
                )
            if task["type"] not in ("work", "defect"):
                fail(f"{where}.type must be 'work' or 'defect', got {task['type']!r}")

            # (e) bad_dependency_index
            deps = task.get("dependencies", [])
            if not isinstance(deps, list):
                fail(
                    f"goals[{goal_idx}].tasks[{task_idx}].dependencies must "
                    f"be an array, got {type(deps).__name__}"
                )
            for dep_pos, dep in enumerate(deps):
                # String identifiers (e.g. 'W47') reference pre-existing tasks
                # outside the batch — they are not validated here.
                if isinstance(dep, str):
                    continue
                if not isinstance(dep, int) or isinstance(dep, bool):
                    fail(
                        f"goals[{goal_idx}].tasks[{task_idx}]"
                        f".dependencies[{dep_pos}] must be a non-negative "
                        f"integer index or a string identifier, "
                        f"got {dep!r}"
                    )
                if dep < 0:
                    fail(
                        f"goals[{goal_idx}].tasks[{task_idx}]"
                        f".dependencies[{dep_pos}] = {dep} is negative"
                    )
                if dep >= len(goal["tasks"]):
                    fail(
                        f"goals[{goal_idx}].tasks[{task_idx}]"
                        f".dependencies references index {dep} but goal "
                        f"only has {len(goal['tasks'])} tasks "
                        f"(valid indices 0..{len(goal['tasks']) - 1})"
                    )
                if dep >= task_idx:
                    # Self-reference or forward reference — both are invalid;
                    # array-index dependencies must point to a task that
                    # appears EARLIER in the same goal's tasks array.
                    fail(
                        f"goals[{goal_idx}].tasks[{task_idx}]"
                        f".dependencies references index {dep} which is at "
                        f"or after the referencing task's own position "
                        f"{task_idx} — array-index dependencies must point "
                        f"to an earlier sibling"
                    )

    # (f) secret_in_batch
    text = "\n".join(strings_in(doc))
    for env_file in env_files():
        for name, secret in secrets_in(env_file):
            if secret in text:
                fail(
                    f"the batch holds the value of {name} from {env_file} — "
                    f"remove it from the batch before you retry"
                )

    # All checks passed.


def main(argv: "list[str]") -> "None":
    if len(argv) != 2:
        sys.stderr.write(
            "usage: validate_batch.py <path-to-stride-batch.json>\n"
        )
        sys.exit(2)
    validate(argv[1])


if __name__ == "__main__":
    main(sys.argv)
