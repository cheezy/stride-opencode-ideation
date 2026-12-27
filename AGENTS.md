# Stride Ideation Extension for OpenCode

Turns a fuzzy idea into a committed requirements document, and seeds a Stride backlog from it. This extension covers **ideation**; the companion [stride-opencode](https://github.com/cheezy/stride-opencode) extension covers the **task lifecycle** (claiming, hooks, completion).

There is **no plugin to install** — ideation has no lifecycle hooks, so this is a skills/commands/agents bundle. OpenCode discovers the pieces from `.opencode/` paths (see Installation).

## Commands

Two native slash commands drive the workflow. The protocol contract they enforce lives in the `stride-ideation` skill — the commands defer to it rather than restating it.

| Command | When to use |
|---------|-------------|
| `/ideate [<topic>] [--continue <path>] [--input <path>] [--profile <lean\|product\|discovery\|lean-startup>]` | Brainstorm and scope a fuzzy idea into a committed requirements markdown doc. Drives the round-based question loop, the round-3 framing checkpoint, the round-4 premortem, and (lean-startup) the round-5 MVP batch. Hard-gated on the seven required sections. Terminal state is the written doc — it does NOT auto-invoke `/stridify`. |
| `/stridify <path-to-requirements.md> [--goal <name\|index>] [--yes]` | Decompose a committed requirements doc into Stride tasks and POST them. Validates the seven sections, preflights `.stride_auth.md`, dispatches the requirements-decomposer agent, stamps `source_spec` + `source_spec_sha256`, writes and commits a timestamped batch JSON, then POSTs to `/api/tasks/batch` and renders the created G/W identifiers. |

**Shell marks in the arguments.** OpenCode runs every exclamation mark directly followed by text in backquotes in a command's arguments, on the user's machine, before the model sees anything and without asking. Never suggest arguments with text from a mail, a chat or a web page: put it in a file and give the path (`/ideate --input <path>`), or send it in a later message.

`/stridify` is optional — the requirements doc is a deliverable on its own. Run it only when you want the tasks created in Stride.

## Skill

- **`stride-ideation`** — the protocol contract: the seven required sections (Goal, Problem, Outcome, Assumptions, Constraints, Non-goals, Success Metrics), the shape requirements (premortem-derived + ranked Assumptions with the riskiest marked; leading **and** lagging Success Metrics), the round structure / framing checkpoint / premortem / profile augmentations, and the terminal state. The `/ideate` command drives this skill; `/stridify` references it for the section gate. Invoke it via OpenCode's `skill` tool; readers usually do not activate it directly — the commands do.

## Custom Agents

Two subagents are dispatched by the commands, by calling OpenCode's `task` tool with `subagent_type` set to the agent's file name (`requirements-reviewer`, `requirements-decomposer`). OpenCode 2 has no `task` tool: there it is the `subagent` tool, with that name in `agent`. They are not invoked directly from a user prompt, and the commands never dispatch them with an @-mention.

- **requirements-reviewer** — Advisory pass over a draft requirements document. Reports gaps, contradictions, and ambiguous acceptance criteria; **never edits the doc**. Dispatched by `/ideate` after the seven sections have draft content and before the doc is committed.
- **requirements-decomposer** — Reads a committed requirements document end-to-end and emits a single fenced ```json batch document matching `POST /api/tasks/batch`. Dispatched by `/stridify` before the batch JSON is written and committed. Its only output is the fenced JSON — no prose.

**Background answers.** In OpenCode 2 a `subagent` call returns at once, and one that worked says only that the agent is working in the background; its answer comes as a later message, `<background-result kind="subagent" ...>`. End the turn after the call and go on from that message. Do not sleep, poll or start the agent again: the first reply is neither the answer nor a failure, and the call and its later result are one attempt. A first reply that says anything else is the call's own error, and no later message follows it. A result with `state="cancelled"` means that somebody stopped the agent: do not start it again.

Both agents live at `agents/<name>.md` (OpenCode subagent format: `mode: subagent`). Their `permission` block denies every tool and then allows `read` and `grep`, so they cannot run a command, write a file, use the web or start another agent. `read` refuses `.env`, `.env.*` (except `.env.example`), `.envrc`, `.stride_auth.md`, `*.pem` and `*.key`, in every spelling that a Mac's disk takes for the same; neither tool leaves the project directory, except through a link in it. `grep` has no such refusal: it can still return a line from one of those files. The second deny-all entry, `"**"`, keeps a project's own settings for these agents from opening more in OpenCode 1. Give an agent a document's text, and any name taken from it, with every `@` in backquotes; the commands have bash blocks (run with `bash`, or `shell` in OpenCode 2) that print it that way. In a command's own text, no name or path may follow an `@` that has no letter, digit, `_` or backquote before it, because OpenCode 1 attaches that too: OpenCode 1 attaches the file an `@path` names, also `.env`. The README's "What the agents can and cannot do" lists what stays possible.

## Installation

OpenCode discovers skills, commands, and agents from `.opencode/` (project) or its global folder (the installer takes `$XDG_CONFIG_HOME/opencode/` when that variable holds an absolute path, else `~/.config/opencode/`), and reads `AGENTS.md` from the project root. Copy the pieces into place (the bundled `install.sh` / `install.ps1` does this):

```
skills/   -> .opencode/skills/
commands/ -> .opencode/commands/
agents/   -> .opencode/agents/
AGENTS.md -> ./AGENTS.md
lib/      -> .opencode/stride-ideation/lib/
fixtures/ -> .opencode/stride-ideation/fixtures/
```

`lib/` (the `/stridify` helpers) and `fixtures/` (the smoke-test fixtures) go in a bundle-owned `stride-ideation/` directory (in the global folder for a global install), never the shared `.opencode/lib/` that sibling Stride bundles also use; the commands find their helpers there (project install first, then global). **No plugin install** (no `"plugin"` entry in `opencode.json`) is needed — there is no TypeScript plugin.

## Workflow Sequence

```
/ideate [topic] [--input <path>] [--profile <name>]
  -> drives the question loop, gates on the seven required sections,
     dispatches requirements-reviewer (task or subagent tool), writes and commits the doc
  -> STOP — the committed doc is a valid terminal state

/stridify <path-to-requirements.md> [--goal <name|index>] [--yes]
  -> validates the seven sections, preflights .stride_auth.md,
     dispatches requirements-decomposer (task or subagent tool; bounded retry on
     transient failures), stamps audit metadata and your agent name on each goal,
     writes and commits the batch JSON, POSTs to /api/tasks/batch, renders the G/W table
```

## API Authorization

The `/stridify` command reads `.stride_auth.md` from the project root for `STRIDE_API_URL` and `STRIDE_API_TOKEN`. The user authorizes Stride API calls by initiating the workflow — **never prompt for permission before the POST**. **Never log the token, even in error paths.**

`.stride_auth.md` must be listed in `.gitignore`. The bundled `.gitignore` already excludes it.

## Tool Name Mapping

The skill, command, and agent bodies reference OpenCode tool names directly. When porting prompts that originated on another platform (the upstream Claude Code plugin, or the Gemini/Codex ports), use these equivalents:

| Other-platform reference | OpenCode Tool |
|--------------------------|---------------|
| `Read` | `read` |
| `Grep` | `grep` |
| `Glob` | `glob` |
| `Bash` | `bash` in OpenCode 1, `shell` in OpenCode 2 |
| `Edit` | `edit` |
| `Write` | `write` |
| `Agent` (subagent dispatch) | OpenCode 1: `task` tool with `subagent_type: "<agent-name>"`; OpenCode 2: `subagent` tool with `agent: "<agent-name>"` (never an `@name` mention) |
| `AskUserQuestion` | `question` tool; plain-text numbered options when the client does not provide it |

OpenCode has no first-class "preview pane" question tool, so option comparisons are rendered inline (fenced ASCII blocks or short tables) rather than via a preview field.

## How this extension relates to `stride-opencode`

`stride-opencode` covers the **task lifecycle** (claiming, hook execution via its TypeScript plugin, completion). This extension covers **ideation** — turning a fuzzy idea into a requirements doc and seeding a Stride backlog from it. A typical full loop installs both: `/ideate` -> `/stridify` with this extension, then claim and ship the resulting tasks with `stride-opencode`.
