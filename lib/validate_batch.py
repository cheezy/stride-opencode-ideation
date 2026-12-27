#!/usr/bin/env python3
"""Validate a Stride batch JSON document produced by /stridify.

Usage:
    python3 lib/validate_batch.py <path-to-stride-batch.json>

Exits 0 on success. It can still print warnings to stdout, one line each:

    stride-ideation: warning: <message naming the JSON path>

Exits 1 on the first violation and prints no warning then, only a single line
to stderr:

    stride-ideation: <error message naming the failing JSON path>

The named error variants, in the order they are looked for:

  (a) parse_error           - input is not valid JSON
  (f) secret_in_batch       - a string holds the value of a key, token or
                              password from one of the project's .env files,
                              word for word. Values under 12 characters or
                              with a space are not looked for, and folders
                              of installed packages are skipped.
                              An agent's search can return such a line, and
                              the batch is committed and sent to Stride. The
                              message names the key and the file, not the
                              value. The Stride token is ship.sh's own check.
  (b) wrong_root_key        - root has 'tasks' (instead of, or alongside,
                              'goals') or any key other than 'goals', the
                              agent's name and the local audit fields
  (c) empty_goals           - 'goals' is missing, not an array, or empty
  (d) goal_missing_field    - a goal entry lacks title, type, or tasks, or a
                              task is not an object with a non-empty string
                              title and a type of 'work' or 'defect'
  (e) bad_dependency_index  - a task's dependencies[] index references an
                              array slot that does not exist OR points to a
                              task at or after the referencing task's own
                              position (forward reference)
  (g) length_limit          - the title of a goal or task, its
                              created_by_agent, an entry of its
                              security_considerations, or agent_name, has
                              more than 255 characters. The server refuses
                              the whole batch for one, and has no such limit
                              on pitfalls or on the notes of key_files.

With --stamped, for the file that /stridify wrote in Step 8c, it also fails
unless every goal names the same agent in created_by_agent and nothing else in
the batch names one.

The warnings, which never change the exit code:

  - a string or key is shaped like a Stride token or a Bearer value. The
    message names its place and never the text.
  - a task has nothing in one of the five fields that the review queue grades.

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

# A Stride token, or the value of a Bearer header. The digit or capital keeps
# "Bearer authentication" and names such as stride_api_token_name out.
SECRET_SHAPE = re.compile(
    r"stride_[a-z]{2,10}_(?=[\w+/=.-]{0,200}[A-Z0-9])[\w+/=.-]{8,}"
    r"|\b[Bb][Ee][Aa][Rr][Ee][Rr]\s+(?=[\w+/=.~-]{0,200}[0-9])[\w+/=.~-]{8,}",
    re.ASCII,
)

# A text of the batch that a message may repeat: a few words without a digit,
# or something too short for a key. Keys of every other kind stay out of it.
PLAIN = re.compile(r"\D{1,40}|.{0,11}")

ROOT_KEYS = ("goals", "source_spec", "source_spec_sha256", "decomposition_notes")
# Where a batch may name the agent besides its goals. ship.sh sends agent_name;
# created_by_agent means nothing at the root, so it is not sent.
AUTHOR_KEYS = ("agent_name", "created_by_agent")

# The columns are varchar(255), which counts characters as len() does.
MAX_LENGTH = 255

GRADED_FIELDS = (
    "acceptance_criteria",
    "testing_strategy",
    "security_considerations",
    "pitfalls",
    "patterns_to_follow",
)


def fail(message: str) -> "None":
    sys.stderr.write(f"stride-ideation: {message}\n")
    sys.exit(1)


def warn(message: str) -> "None":
    print(f"stride-ideation: warning: {message}")


def may_be_secret(text: str) -> bool:
    return bool(SECRET_SHAPE.search(text)) or not PLAIN.fullmatch(text)


def shown(value: Any) -> str:
    """A value of the batch for a message, unless it may be a secret."""
    # Its strings, not str(value): in a list, str() writes a tab as two characters.
    if any(map(may_be_secret, strings_in(value))):
        return "<hidden: may be a key or token>"
    return repr(value)


def secret_places(value: Any, place: str = "") -> "Iterator[str]":
    """The JSON path of each key and string that is shaped like a secret."""
    if isinstance(value, dict):
        for key, item in value.items():
            hidden = SECRET_SHAPE.search(key)
            # ascii(), so that a key can neither break the line nor be unprintable.
            name = "<hidden key>" if may_be_secret(key) else ascii(key)[1:-1]
            inner = f"{place}.{name}" if place else name
            if hidden:
                yield inner
            yield from secret_places(item, inner)
    elif isinstance(value, list):
        for index, item in enumerate(value):
            yield from secret_places(item, f"{place}[{index}]")
    elif isinstance(value, str) and SECRET_SHAPE.search(value):
        yield place


def check_lengths(where: str, item: "dict[str, Any]") -> "None":
    """(g) length_limit, for one goal or task."""
    entries = item.get("security_considerations")
    limited = [(name, item.get(name)) for name in ("title", "created_by_agent")]
    if isinstance(entries, list):
        limited += [(f"security_considerations[{i}]", entry) for i, entry in enumerate(entries)]
    for name, value in limited:
        check_length(f"{where}.{name}", value)


def check_length(where: str, value: Any) -> "None":
    if isinstance(value, str) and len(value) > MAX_LENGTH:
        fail(
            f"{where} is {len(value)} characters long — Stride "
            f"takes at most {MAX_LENGTH} there and refuses the whole batch"
        )


def check_stamp(doc: "dict[str, Any]") -> "None":
    """The author that /stridify's Step 8b sets: on every goal, and nowhere else.

    It cannot be added once a goal exists, and a name elsewhere came from the
    decomposer.
    """
    names = [goal.get("created_by_agent") for goal in doc["goals"]]
    for goal_idx, name in enumerate(names):
        if not isinstance(name, str) or not name.strip():
            fail(f"goals[{goal_idx}].created_by_agent holds no name - set it as Step 8b says")
    if len(set(names)) > 1:
        fail("the goals name different agents in created_by_agent - set it as Step 8b says")
    places = [(key, doc, key) for key in AUTHOR_KEYS]
    for goal_idx, goal in enumerate(doc["goals"]):
        places.append((f"goals[{goal_idx}].agent_name", goal, "agent_name"))
        for task_idx, task in enumerate(goal["tasks"]):
            places += [(f"goals[{goal_idx}].tasks[{task_idx}].{key}", task, key) for key in AUTHOR_KEYS]
    for where, item, key in places:
        if key in item:
            fail(f"{where} names an agent too - only a goal's created_by_agent does, so remove it as Step 8b says")


def is_empty(value: Any) -> bool:
    """True of nothing, of spaces, and of a list or object that holds no more."""
    if isinstance(value, dict):
        return all(map(is_empty, value.values()))
    if isinstance(value, list):
        return all(map(is_empty, value))
    return value is None or (isinstance(value, str) and not value.strip())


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


def validate(path: str, stamped: bool = False) -> "None":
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

    # (f) secret_in_batch, before any check whose message repeats a text of
    # the batch
    text = "\n".join(strings_in(doc))
    for env_file in env_files():
        for name, secret in secrets_in(env_file):
            if secret in text:
                fail(
                    f"the batch holds the value of {name} from {env_file} — "
                    f"remove it from the batch before you retry"
                )

    # (b) wrong_root_key
    unexpected = ", ".join(shown(key) for key in sorted(doc) if key not in ROOT_KEYS + AUTHOR_KEYS)
    if "goals" not in doc:
        if "tasks" in doc:
            fail(
                "root key 'tasks' is the most common batch-API mistake — "
                "Stride's POST /api/tasks/batch requires root key 'goals'. "
                "Rename 'tasks' to 'goals' at the JSON root and retry."
            )
        # Surface whatever non-'goals' key the agent picked instead.
        if unexpected:
            fail(
                f"root object is missing the required 'goals' array "
                f"(saw unexpected key(s): {unexpected})"
            )
        fail("root object is missing the required 'goals' array")

    if "tasks" in doc:
        fail(
            "root has a stray 'tasks' key alongside 'goals' — Stride's "
            "POST /api/tasks/batch reads only 'goals', so those tasks would be "
            "silently dropped. Move them into a goal's 'tasks' array or remove "
            "the root 'tasks' key."
        )

    if unexpected:
        fail(
            f"root has unexpected key(s) alongside 'goals': {unexpected} — a "
            f"batch root holds only 'goals', 'agent_name' and the local audit fields "
            f"{', '.join(ROOT_KEYS[1:])}"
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
                f"got {shown(goal['type'])}"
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
                fail(f"{where}.type must be 'work' or 'defect', got {shown(task['type'])}")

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
                        f"got {shown(dep)}"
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

    # (g) length_limit
    for goal_idx, goal in enumerate(goals):
        check_lengths(f"goals[{goal_idx}]", goal)
        for task_idx, task in enumerate(goal["tasks"]):
            check_lengths(f"goals[{goal_idx}].tasks[{task_idx}]", task)
    # Last: ship.sh copies it from the goals, which are what the file holds.
    check_length("agent_name", doc.get("agent_name"))

    if stamped:
        check_stamp(doc)

    # All checks passed. Only warnings from here on.
    for place in secret_places(doc):
        warn(
            f"{place} is shaped like a key or token - take it out if it is "
            f"one: the batch is committed, and everyone on the board can read it"
        )
    for goal_idx, goal in enumerate(goals):
        for task_idx, task in enumerate(goal["tasks"]):
            for field in GRADED_FIELDS:
                if is_empty(task.get(field)):
                    warn(
                        f"goals[{goal_idx}].tasks[{task_idx}].{field} is missing "
                        f"or empty - Stride grades it when the task is reviewed"
                    )


def main(argv: "list[str]") -> "None":
    stamped = argv[1:2] == ["--stamped"]
    paths = argv[2:] if stamped else argv[1:]
    if len(paths) != 1:
        sys.stderr.write(
            "usage: validate_batch.py [--stamped] <path-to-stride-batch.json>\n"
        )
        sys.exit(2)
    validate(paths[0], stamped)


if __name__ == "__main__":
    main(sys.argv)
