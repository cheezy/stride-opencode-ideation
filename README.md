# Stride Ideation for OpenCode

Turn an idea into shipped Stride tasks — from OpenCode.

This extension provides brainstorming and ideation commands for projects that use [Stride](https://www.stridelikeaboss.com). It is the [OpenCode](https://opencode.ai) port of [`cheezy/stride-ideation`](https://github.com/cheezy/stride-ideation) (Claude Code). Run `/ideate` to drive an interactive ideation session that produces a committed requirements markdown document. Stop there if you just want a written spec — or run `/stridify` to decompose the requirements into a Stride batch JSON, commit it for audit, and POST it to the Stride API in a single invocation.

> **No plugin to install.** Ideation has no lifecycle hooks, so this is a skills/commands/agents bundle — there is no TypeScript plugin and no `"plugin"` entry to add to `opencode.json`. OpenCode discovers the pieces from `.opencode/` paths (see Installation).

## Overview

The two native slash commands:

```text
/ideate [<topic>] [--continue <path>] [--input <path>] [--profile <lean|product|discovery|lean-startup>]
  Interactive ideation session. Drives a Q&A loop with you to produce a
  timestamped requirements markdown doc. Stop here if you only want a spec.
  --input seeds draft sections from a freeform brain-dump file
  (read-only; never committed).

/stridify <path-to-requirements.md> [--goal <name|index>] [--yes]
  End-to-end pipeline: validates the requirements doc, preflights auth,
  dispatches the decomposer agent, stamps audit metadata, writes and
  commits a sibling Stride batch JSON, then POSTs it to /api/tasks/batch
  on your Stride instance and renders the created G/W identifiers.
  --goal scopes the dispatch to one surface from the doc's
  ## Decomposition seams section (see "Resilience model" below).
  --yes (alias --auto-approve) bypasses the preview-and-approval gate
  for scripted, non-interactive runs.

/stridify --batch <path-to-stride-batch.json> [--yes]
  Ships an existing batch JSON — one a declined approval gate, a failed
  POST or a retry-exhausted run left on disk — without decomposing again:
  validates it, previews it, asks for approval (unless --yes), and POSTs it
  through lib/ship.sh. Commits nothing; cannot be combined with --goal.
```

`/ideate` is hard-gated on seven required sections (Goal, Problem, Outcome, Assumptions, Constraints, Non-goals, Success Metrics) plus shape requirements on Assumptions (ranked, riskiest marked, premortem-derived) and Success Metrics (both leading and lagging indicators). `/stridify` is gated on a passing structural validation of the decomposer's output before it commits or POSTs anything.

## Installation

OpenCode discovers skills in `.opencode/skills/`, commands in `.opencode/commands/`, and agents in `.opencode/agents/`, and reads `AGENTS.md` from the project root (or their equivalents in its global folder, for which the installer takes `$XDG_CONFIG_HOME/opencode/` when that variable holds an absolute path, else `~/.config/opencode/`).

### What you need

- OpenCode 1 or OpenCode 2. The installation is the same for both.
- `git`, and for `/stridify` also `python3` and `curl`.
- On Windows, [Git Bash](https://gitforwindows.org) or WSL as OpenCode's shell. The commands run bash steps, which PowerShell cannot run.

### Using the bundled installer

Clone the bundle outside your project, so that the clone does not end up in your project's repository:

```bash
git clone https://github.com/cheezy/stride-opencode-ideation.git "$HOME/stride-opencode-ideation"
```

Then install it into one project, from that project's root folder. It goes into `.opencode/` there:

```bash
cd ~/my-project
"$HOME/stride-opencode-ideation/install.sh"
```

Or install it for all projects. It goes into `$XDG_CONFIG_HOME/opencode/` when that variable holds an absolute path, else into `~/.config/opencode/`:

```bash
"$HOME/stride-opencode-ideation/install.sh" --global
```

On Windows, use the PowerShell installer, for one project or for all:

```powershell
cd ~\my-project
& "$HOME\stride-opencode-ideation\install.ps1"
```

```powershell
& "$HOME\stride-opencode-ideation\install.ps1" -Global
```

Or install without cloning first (the script downloads the bundle itself), into one project from its root folder, or for all projects:

```bash
curl -fsSL https://raw.githubusercontent.com/cheezy/stride-opencode-ideation/main/install.sh | bash
```

```bash
curl -fsSL https://raw.githubusercontent.com/cheezy/stride-opencode-ideation/main/install.sh | bash -s -- --global
```

Restart OpenCode afterwards; OpenCode 2 keeps a background server, so run `opencode service restart` first. It then lists `/ideate` and `/stridify`.

The installer only copies from a directory that is this bundle — one that has `commands/stridify.md`, `commands/ideate.md` and `lib/filename.sh`. Piped like this, it has no directory of its own, so it always downloads the bundle; it never mistakes your project (even one with its own `AGENTS.md` and `skills/`) for the bundle, and it never reads or copies `.stride_auth.md`. The piped form installs whatever is on `main` at that moment, unpinned and unverified; to install a release you have reviewed, clone its tag instead (`git clone --depth 1 --branch v<version> https://github.com/cheezy/stride-opencode-ideation.git`) and run that checkout's `install.sh`.

#### Updating

Get the new version and run the installer again, in each project that has an install of its own and once for a global one if you have it. Then restart OpenCode; with OpenCode 2, run `opencode service restart` first.

These steps use the clone in your home folder, as above. The README of 0.5.0 and before had you clone into the folder you were in, perhaps inside your project: use that folder instead, or make a new clone as above.

```bash
git -C "$HOME/stride-opencode-ideation" pull
cd ~/my-project
"$HOME/stride-opencode-ideation/install.sh"
```

For a global install, the last step is:

```bash
"$HOME/stride-opencode-ideation/install.sh" --global
```

On Windows, in PowerShell, with `-Global` at the end of the last line for a global install:

```powershell
git -C "$HOME\stride-opencode-ideation" pull
cd ~\my-project
& "$HOME\stride-opencode-ideation\install.ps1"
```

If you cloned a tag, clone the new tag into a new folder instead of pulling. If you installed with `curl`, run the same line again.

The installer replaces the installed commands, agents, skill and helpers, so changes you made in those files are lost. That includes a `grep: allow` you took out of the agents. In `AGENTS.md` it changes only its own block. When you have both a project install and a global one, update both.

#### Where the files go

| From the bundle | Project install | Global install |
|---|---|---|
| `skills/`, `commands/`, `agents/` | `.opencode/skills/`, `.opencode/commands/`, `.opencode/agents/` | `~/.config/opencode/skills/`, `.../commands/`, `.../agents/` |
| `lib/`, `fixtures/` | `.opencode/stride-ideation/lib/`, `.opencode/stride-ideation/fixtures/` | `~/.config/opencode/stride-ideation/lib/`, `.../stride-ideation/fixtures/` |
| `AGENTS.md` | `./AGENTS.md` (managed block) | `~/.config/opencode/AGENTS.md` (managed block) |

`~/.config` stands for `$XDG_CONFIG_HOME` when that variable holds an absolute path; an empty one counts as unset. The installer and the commands also ignore a relative one, as the XDG rule says, but OpenCode uses it as it is and would not list the install, so the installer prints a `Note:` line: set an absolute path. The installer prints the folder it used, and the commands look there and then in `~/.config` for their helpers. If you set the variable after a global install, run the installer again: OpenCode no longer reads `~/.config/opencode/`. The installer leaves the older copy there in place and prints one `Note:` line naming it. This bundle's own test suites (`lib/test-*`) are not installed; copies from an earlier install also stay, and are named once.

The helpers live in a `stride-ideation/` directory of their own, not the shared `.opencode/lib/` and `.opencode/fixtures/` that other Stride OpenCode bundles also install into. Installs before this layout copied them flat into those shared directories; the installer leaves any such files in place (another bundle may own a file of the same name) and prints one `Note:` line naming them, so you can remove them yourself.

#### Your existing `AGENTS.md` is preserved

The installer never overwrites a user-authored `AGENTS.md`. Its guidance is
confined to a clearly delimited **managed block**:

```markdown
<!-- BEGIN stride-ideation -->
<!-- Managed by the stride-opencode-ideation installer; content between these markers is regenerated on each install. Add your own notes outside this block. -->
...ideation guidance...
<!-- END stride-ideation -->
```

- **No `AGENTS.md` yet** — the file is created containing the managed block.
- **You already have an `AGENTS.md`** — all of your content is kept; the managed
  block is appended (or, if already present, refreshed in place).
- **Re-running the installer is idempotent** — it updates only the managed block
  and never duplicates the guidance. Keep your own notes *outside* the markers;
  anything between them is regenerated on each install.

`install.sh` and `install.ps1` behave identically.

### Manual install

Into one project, from its root folder. Run all blocks in the same terminal.

Clone the bundle into a new temporary folder:

```bash
SRC="$(mktemp -d)"
git clone https://github.com/cheezy/stride-opencode-ideation.git "$SRC"
```

Copy the skill, the commands and the agents:

```bash
mkdir -p .opencode/skills .opencode/commands .opencode/agents
cp -R "$SRC/skills/." .opencode/skills/
cp -R "$SRC/commands/." .opencode/commands/
cp "$SRC"/agents/*.md .opencode/agents/
```

Copy the helpers and the fixtures into a `stride-ideation/` directory of their own, side by side. `/stridify` and `/ideate` need the helpers, and the smoke test needs the fixtures. The last line removes the bundle's own tests, which are of no use in your project:

```bash
mkdir -p .opencode/stride-ideation
cp -R "$SRC/lib" .opencode/stride-ideation/
cp -R "$SRC/fixtures" .opencode/stride-ideation/
rm -f .opencode/stride-ideation/lib/test-* .opencode/stride-ideation/lib/both_shells.sh
```

Add the guidance to your `AGENTS.md`. Never copy the bundle's file over your own: that would replace your content. This adds it as the managed block that `install.sh` writes, unless the block is there already:

```bash
if [ -s "$SRC/AGENTS.md" ] && ! grep -qsxF '<!-- BEGIN stride-ideation -->' AGENTS.md; then
  {
    echo
    echo '<!-- BEGIN stride-ideation -->'
    cat "$SRC/AGENTS.md"
    echo '<!-- END stride-ideation -->'
  } >> AGENTS.md
fi
```

Restart OpenCode afterwards, as after the installer.

There is **no `"plugin"` step** — this bundle ships no TypeScript plugin.

## Setup

`/stridify` needs Stride API credentials. Create `.stride_auth.md` in your project root:

```markdown
- **API URL:** `https://www.stridelikeaboss.com`
- **API Token:** `stride_...`
- **User Email:** `you@example.com`
```

Add `.stride_auth.md` to your project's `.gitignore` — it holds a secret token, and the installer does not do this for you. `/ideate` needs no credentials.

Both commands commit what they write, so start OpenCode in a git repository or in one of its subfolders; anywhere else they say so before their first question and stop. Their scratch files go into `.stride/`, which keeps itself out of git with a `.gitignore` of its own; your project's `.gitignore` is not changed.

## Commands

Both commands work in OpenCode 1 and OpenCode 2. OpenCode 2 runs their agents in the background: the command says that the agent is working and stops, and goes on by itself when the agent's answer comes. You can type something else in the meantime.

**Never put text from somewhere else into a command's arguments.** OpenCode runs every shell mark in them, an exclamation mark directly followed by text in backquotes: it runs that text as a command on your machine, without asking and before the model sees anything. The commands cannot prevent it. There are two safe ways to give them a mail, a chat or a web page:

- save the text in a file and give the path, as in `/ideate --input notes.md`, or
- start the command with a topic in your own words and send the text in a later message.

### /ideate

Drives the round-based ideation loop defined by the `stride-ideation` skill: Rounds 1–2 capture Goal/Problem/Outcome and the boundary conditions; Round 3 is a mandatory framing checkpoint; Round 4 is a mandatory premortem that folds failure modes into the Assumptions section and ranks them; the `lean-startup` profile adds a Round 5 MVP-design batch. After the premortem (and the Round-5 batch under `lean-startup`) and before the reviewer pass, a mandatory, profile-independent **challenge gate** stress-tests the design via four components — an assumption-confidence audit (rate every assumption `high`/`medium`/`low`), a blind-spot scan, two distinct alternative approaches, and a cost/risk/complexity/timeline trade-off comparison — surfaced through OpenCode's `question` tool as a single multi-select decision with an explicit "Challenge nothing — write as-is" choice. The gate is advisory and never blocks the write: the confidence ratings fold into the Assumptions entries in place, and the blind spots, the two alternatives, and the trade-off comparison fold into a new optional `## Design challenge` section (not one of the seven gated sections). After all seven sections have content, the `requirements-reviewer` agent runs an advisory pass, then the doc is written and committed. The terminal state is the written document — `/ideate` never auto-invokes `/stridify`.

Profiles: `lean` (default — no profile-specific additions; runs the shared core only), `product` (adds JTBD framing + Concrete Example section), `discovery` (adds Why-now + Alternatives), `lean-startup` (adds the Round-5 MVP / Validation experiment section).

### /stridify

Validates the requirements doc's seven sections, preflights `.stride_auth.md`, and dispatches the `requirements-decomposer` agent to produce a Stride batch JSON. It stamps `source_spec` + `source_spec_sha256` at the JSON root for audit, puts the running agent's name on each goal for the board to show as its author, writes and commits a timestamped sibling batch JSON, strips the audit fields from the POST payload, then POSTs to `/api/tasks/batch` and renders the created G/W identifiers.

#### Resilience model

- **Preflight advisory** when a doc enumerates more than 3 surfaces under `## Decomposition seams`.
- **`--goal <name|index>`** scopes the dispatch to a single surface from `## Decomposition seams`.
- **Bounded decomposer-dispatch retry** — 3 attempts with ~30s / ~90s backoff on HTTP 529 or an "overloaded" error from whichever model provider OpenCode uses, and on network failures. OpenCode 2 often gives an agent's error without its cause; after such a one the command tries once more. It does not start an agent again that you stopped.
- **Fallback** — on retry exhaustion, or when the session offers no agent tool, the assembled prompt is written to a sibling `*-decomposer-prompt.md` file. The Stride API POST itself is not retried; re-invoke on a 4xx/5xx.

## Skill and Agents

- **`stride-ideation`** skill — the protocol contract (required sections, shape requirements, rounds, premortem, challenge gate, profiles, terminal state).
- **`requirements-reviewer`** agent — advisory gap review of a draft doc; reports only, never edits.
- **`requirements-decomposer`** agent — turns a committed doc into a single fenced batch JSON; no prose.

### What the agents can and cannot do

Both agents read project files, and a file's text can try to steer them, so OpenCode itself holds them to these limits, whatever they are told. The limits are the `permission` block at the top of each file in `agents/`:

- **They have two tools, `read` and `grep`.** Every other tool is off, also one that a later OpenCode adds. They cannot run a command, write a file, use the web or start another agent.
- **They cannot leave the project directory**, except through a link in it.
- **`read` refuses secret files:** names with `.env` in them, such as `.env.local` and `.envrc`, `.stride_auth.md`, and names that end in `.pem` or `.key`, in any folder. Other ways to write these names that a Mac's disk takes for the same, such as `.ENV`, are refused too. `.env.example` stays readable.

**The limits do not hide a secret file from search.** OpenCode checks the text an agent searches for, not the file it finds it in, so `grep` can still return a line from `.env` or `.stride_auth.md`. A search of the whole project skips the files in your `.gitignore`, but one that names the file or a pattern such as `.env*` does not. The agents' own text tells them never to do this; a hostile file could talk them out of it.

Other ways past the limits:

- A secret in a file with another name, such as `credentials.json` or `.npmrc`: `read` opens it. Only the agents' text tells them not to.
- A link with another name that points to a secret file.
- In OpenCode 1, your answer "always" when OpenCode asks to read `.env` or to leave the project. It then holds for the agents too, in every session until OpenCode ends, and no rule in the agent files can take it back. Answer "once" instead, or restart OpenCode before you run a command here.
- In OpenCode 1, a rule `"**"` for one of these two agents in the project's own `opencode.json`. Other settings there cannot open more, but one that names an agent's `read` or `grep` switches that tool off.
- In OpenCode 1, the folder where it saves long tool output, when you set `XDG_DATA_HOME`. In its normal place, `~/.local/share/opencode`, the agents cannot open it.

What this means for you: a line an agent finds goes to your model provider, and could end up in the document or batch, which is committed and sent to Stride. `/stridify` refuses a batch that holds your Stride token, or, word for word, the value of a key, token or password from one of the project's `.env` files. It warns you about text shaped like a Stride token or a `Bearer` value, and names only its place. It does not look for a value shorter than 12 characters or with a space in it, for one whose name does not say that it is a key, token or password, for one that an agent reworded, or for a secret from another kind of file. It does not open `.env` files in folders of installed packages: `node_modules`, `deps`, `_build`, `vendor`, `venv` and `.venv`. `/ideate` does not check its document at all, and nothing takes back what went to the model provider. Keep real secrets out of a project whose files you do not trust before you run `/ideate` or `/stridify` in it, and look at what an agent wrote before you approve it. To take search away as well, remove `grep: allow` from your installed copies of the two agent files; the agents can then only list folders and open files one by one.

**`@` in a requirements document.** OpenCode 1 attaches the file that an `@path` in an agent's prompt names, also `.env`, without asking. The commands therefore give the agents each `@` in backquotes, which prevents it. When you start one of the agents yourself with a document's text, do the same.

## Testing

The quick suites run the helpers and the commands' bash blocks by themselves, without OpenCode:

```bash
for suite in lib/test-*.sh; do bash "$suite" || break; done
```

They cannot show that OpenCode finds the bundle or that its commands work there. The host test does: it installs the bundle with `install.sh` and works `/ideate` and `/stridify` inside a real OpenCode 1 and a real OpenCode 2.

```bash
bun test/host/run.ts
```

It takes about a minute and a half. The tests of its own parts run without OpenCode:

```bash
bun test ./test/host
```

It needs [Bun](https://bun.sh), `git`, `curl`, `python3`, `zsh`, and `unzip` and `lsof` on macOS or `tar` on Linux. It exits with 0 only when every case passed in both versions.

- **What it runs.** The commands, agents and skill are listed after a project install and after a global one; `/stridify` works from the global one; `/stridify` whole, with `--goal` and with `--batch`, and `/ideate` for a new topic and with `--continue`, each in bash and in zsh; and, in bash, a decomposer that ends with an error, one that answers without JSON, a harmless shell mark in the arguments of each command, each command in a folder that is not a git repository, an upload that Stride refuses (422), one that fails (500), one to a server that is not there, and a no at the question. It checks that each start of an agent gives exactly one agent, and that in OpenCode 2 its answer comes in the later message that the commands describe. In each case that starts an agent, the agent first tries to read secret files and OpenCode's saved tool output, run a command, write a file and start another agent; its document names secret files with `@`, and one of the projects has settings that allow everything.
- **What it downloads.** The two pinned OpenCode releases, about 180 MB together, from OpenCode's GitHub releases, into a temporary folder. Each is checked against its pinned checksum before it is unpacked. To download them only once, save them as `<folder>/<version>/<file name>` (the run prints the names and addresses) and name the folder:

  ```bash
  OPENCODE_RELEASES_DIR=~/opencode-releases bun test/host/run.ts
  ```

- **What it touches.** A scripted model and a stand-in for the Stride API answer on `127.0.0.1`. The home, the settings and the projects are temporary and the token is made up, so it reads no OpenCode settings, account or `.stride_auth.md` of yours, and it leaves a running OpenCode alone. OpenCode 2 also reads settings in the folders above a project, so the run stops at its start when there are any above your temporary folder (`TMPDIR`), and names them. It also stops there when an `HTTP_PROXY` of yours would get its requests to OpenCode; add `127.0.0.1` to `NO_PROXY` then. It opens its terminals' sockets in `/tmp/opencode-pty-<your user id>`; they are gone at the end, and so is that folder if the run made it. An address anywhere else that something calls through the usual proxy variables is refused and fails the run. At the end, also after Ctrl-C, it stops what it started and removes its folder; only `kill -9` prevents that.
- **What it does not cover.** What a real model writes or whether it follows the command's text: the model is scripted. Nor `--yes`, `--input`, the decomposer's retries after an overload or a network failure, taking up or dropping an unfinished `/ideate` draft, `/ideate` from a global install, `install.ps1` and the PowerShell helpers, and OpenCode versions other than the pinned ones. It does not look for the machine-wide settings that an administrator can set for OpenCode.

To move to a newer OpenCode, change the version and checksums in `RELEASES` in `test/host/setup.ts`.

## How this relates to `stride-opencode`

[`stride-opencode`](https://github.com/cheezy/stride-opencode) covers the **task lifecycle** (claiming, hook execution via its TypeScript plugin, completion). This extension covers **ideation** — turning a fuzzy idea into a requirements doc and seeding a Stride backlog from it. A typical full loop installs both: `/ideate` → `/stridify` here, then claim and ship the resulting tasks with `stride-opencode`.

## License

MIT — see [LICENSE](LICENSE).
