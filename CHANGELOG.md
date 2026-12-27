# Changelog

All notable changes to the Stride Ideation extension for OpenCode are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-12-27

`/ideate` and `/stridify` now work in the real OpenCode 1 and OpenCode 2, in zsh as well as bash. In 0.5.0, `/stridify` failed at once in zsh, the usual shell on a Mac.

**Run the installer again to get these fixes:** in each project that has an install of its own, and with `--global` for a global one. Then restart OpenCode; OpenCode 2 keeps a background server, so run `opencode service restart` first. The README's new section "Updating" has the steps. The installer replaces the installed commands, agents and skill, so changes you made in those files are lost; your own text in `AGENTS.md` stays.

**One thing works differently:** `/stridify --batch` now needs a git repository, as the other ways to start the commands do.

### Security — the agents have only the tools they need, and `read` refuses `.env` and other common secret files (D560)

- **The two agents could open `.env`, `.stride_auth.md` and key files without asking you.** They now have `read` and `grep` and nothing else. `read` refuses `.stride_auth.md`, names with `.env` in them, and names that end in `.pem` or `.key`. `.env.example` stays readable, and so does a secret in a file with another name.
- **If you ran an earlier version in a project with real secrets**, a secret can have reached your model provider, or a committed requirements document or batch. Look in those files, but finding nothing there does not show that the provider never got it. Replace every secret that an agent may have opened, your Stride token included.
- **In OpenCode 2 they could start another agent, which could run commands.** They no longer can. A tool that a later OpenCode adds is off for them too.
- **In OpenCode 1, a requirements document could bring a secret file to the model by naming it.** `/ideate` and `/stridify` now write such names so that OpenCode does not attach the file.
- **In OpenCode 1 they could read OpenCode's saved tool output**, which can hold what an earlier command printed. They can no longer open its normal folder.
- **`/stridify` refuses a batch that holds a key, token or password from one of the project's `.env` files word for word**, when the value has at least 12 characters and no space, and names the key and the file, not the value. The README lists what it does not look for. The check that keeps your Stride token out of a batch now also finds one written with JSON escapes.
- **Search can still return a line from a secret file.** OpenCode has no rule that prevents it. The README's new section "What the agents can and cannot do" says what that means for you.
- **The README and both commands warn about shell marks in a command's arguments.** OpenCode runs them on your machine before the model sees anything, and a command cannot prevent it. Give text from a mail, a chat or a web page as a file or in a later message.

### Fixed — both commands work when the shell is zsh (D559)

- **`/stridify` failed at once, and `/ideate --continue` stopped before its first question.** A helper used a variable name that zsh ties to `PATH`, so the next command was not found. A new `/ideate` committed its document but offered the finished draft again the next time.
- **With two unfinished drafts for a topic, zsh offered the older one.**
- **Your zsh functions and hooks no longer change a step, nor do aliases on `git`, `grep`, `sed` or `cd`, or on anything the helpers run.** A `git` wrapper could stop `/ideate` with no message, `alias rm=trash` kept a finished draft, and `alias grep=rg` made `--goal` find nothing.
- **Messages show a backslash in a path or a `--goal` value as you typed it**, and saving a draft again works when the shell has `noclobber` on.

### Fixed — both commands follow OpenCode 2 (D561)

- **The commands named only OpenCode 1's tools.** They now name both versions' tools and use the one the session offers.
- **In OpenCode 2 an agent's answer comes later, in a message of its own.** `/stridify` could take the first reply for an answer without JSON and stop, or start the agent again. Both commands now say that the agent is working, stop, and go on when its answer comes.
- **An agent's error in OpenCode 2 often names no cause.** `/stridify` now tries once more after such an error and then saves the prompt, so that you can go on later. It does not start an agent again that you stopped. Without an agent tool, `/stridify` saves the prompt too, and `/ideate` writes its document without the review.

### Fixed — tasks arrive on the board complete, and a batch is refused before your yes, not after it (D562)

- **Tasks could arrive with empty review fields.** The agent that writes the tasks is now told to fill `acceptance_criteria`, `testing_strategy`, `security_considerations`, `pitfalls` and `patterns_to_follow` in each one, and to add a `behaviour_test_matrix` when a task has tests for behaviour that it adds or changes.
- **One title over 255 characters made Stride refuse the whole batch after your yes.** `/stridify` now finds it first, and also a security consideration that is too long and a key that does not belong beside `goals`.
- **`/stridify` warns before its question** about an empty review field and about text shaped like a Stride token or a `Bearer` value. It names only the place of such text.

### Fixed — the board shows who created the goals, and a missing repository is found first (D563)

- **Goals and tasks showed no author.** They now carry the name of the agent that ran `/stridify`. A batch from an earlier version still goes out with `--batch`, without an author. When `/stridify` cannot finish and saves its prompt, the saved instructions say how to add the name.
- **Outside a git repository, `/ideate` asked every question and `/stridify` ran the whole decomposition, and then the commit failed.** Both now check first and say what to do.
- **`/stridify` left its scratch file under `.stride/` for git to commit.** The folder now keeps itself out of git; your project's own `.gitignore` is not changed. If git already tracks that file, `/stridify` stops and gives the command that takes it out.

### Fixed — a global install goes where OpenCode looks, and the bundle's own tests stay out of your project (D564)

- **With `XDG_CONFIG_HOME` set, a global install was reported as done and OpenCode listed none of it.** The installers now use `$XDG_CONFIG_HOME/opencode` when the variable holds an absolute path and `~/.config/opencode` otherwise, and print the folder they used. When they ignore a relative value, which OpenCode does not, they say so. A project install still goes to `.opencode/`.
- **The installers copied the bundle's 34 test suites into your project.** They no longer do.
- **Old files stay where they are.** The installer names an older global copy and old test suites, so that you can remove them yourself.
- `install.ps1` also works from and in a folder whose name holds a `[`.

### Changed — the README (W3397)

- It says what the commands need on your machine, that Windows needs Git Bash or WSL, where to run the installer, and how to update.
- The steps for a manual install put the guidance in `AGENTS.md` between the installer's markers, so that a later run of the installer does not add it a second time. They clone into a new temporary folder, not a fixed one that can hold older files.
- You can paste its code blocks into zsh. A comment with an apostrophe made zsh wait for the closing one and skip the commands after it.

### Added — a test inside the real OpenCode programs (W3396)

- **`bun test/host/run.ts` installs the bundle and works its commands in OpenCode 1.19.6 and 2.6.7**, with a scripted model and a stand-in for the Stride API on your own machine. The README's new section "Testing" says what it covers and what it does not.
- The quick suites that run a helper or a command's bash block now do so in zsh too. New ones check the limits of both agents, and the changelog and README of a release. A PowerShell suite that an error ends early now fails.

## [0.5.0] - 2026-10-01

A hardening pass from a full review of this port (goal G436, 29 findings): the token never reaches a command line or a log, `/stridify` ships through one tested script in bash and PowerShell, every command step runs in the fresh shell OpenCode gives each call, OpenCode's own template expansion no longer corrupts the commands, commits contain only the artifact, autosave works, the validators and the `--goal` resolver agree, the installers never mistake your project for the bundle, a `--batch` recovery mode replaces hand-written curls, the Windows path reaches parity, and the agent prompts and docs stop contradicting themselves.

### Fixed — `/stridify` ships through one script, with the token off every command line (D316)

- **New `lib/ship.sh`** reads `.stride_auth.md`, strips the audit fields, re-validates the exact payload, POSTs it and renders the created identifiers in one process. The token reaches curl as a config on its stdin (`curl -K -`), never on argv or on disk; the payload goes as `--data-binary @file`; response bodies and curl errors are printed verbatim with the token and any `Bearer` value scrubbed; a payload containing the token is refused; a caller's `xtrace`/`allexport` is turned off. `--check-auth` is the Step 3 preflight. Covered by `lib/test-ship.sh`.
- **`.stride_auth.md` is found from a subdirectory.** The lookup is `$STRIDE_AUTH_FILE`, else the git toplevel of the working directory, else the current directory — replacing the `OPENCODE_PROJECT_DIR` / `CLAUDE_PROJECT_DIR` / `$PWD` chain, which missed the file whenever neither variable was set and the command ran from a subdirectory.
- **`lib/read_auth.py` shell-quotes its output**, so `eval`ing it can no longer execute anything the auth file contains.
- **`commands/stridify.md`** Steps 3, 9 and 10 now run `lib/ship.sh` instead of an `eval` plus a hand-written `curl -H "Authorization: Bearer …"`; the decline message and recovery README point at it too, and the false claim that curl hides the token is gone.
- **`lib/run_smoke_test.sh --live`** ships through `lib/ship.sh`, and its stage captures use a per-run `mktemp -d` directory instead of fixed `/tmp/sm-*.err` paths.

### Fixed — the installers no longer mistake your project for the bundle, and the helpers get a directory of their own (D317)

- **`curl … | bash` installed the user's own project.** Piped, `install.sh` has no script directory: `BASH_SOURCE[0]` aborted under `set -u`, the script directory fell back to the current one, and a project with its own `AGENTS.md` and `skills/` was copied into `.opencode/` as if it were the bundle. The script directory now defaults safely to empty, and a directory counts as the bundle only when it has `commands/stridify.md`, `commands/ideate.md` and `lib/filename.sh`; otherwise the installer downloads it, and refuses a download that fails the same check. `install.ps1` does the same under `irm | iex`.
- **`lib/` and `fixtures/` install to `.opencode/stride-ideation/`** (`~/.config/opencode/stride-ideation/` globally) instead of the `.opencode/lib/` and `.opencode/fixtures/` that sibling Stride bundles share. Files an older install left in the shared directories are not touched; one `Note:` line names them.
- **`install.ps1 -Global` works on macOS and Linux.** The global directory is built from `$HOME` (falling back to `USERPROFILE`) with two-argument `Join-Path` segments instead of `$env:USERPROFILE` plus a backslash.
- **New `lib/test-install.sh` and `lib/test-install.ps1`** run each installer against scratch projects with a stubbed `git`: piped from a look-alike project, a local checkout, a re-install, legacy flat files, global mode, an orphaned `BEGIN` marker, and a download that is not the bundle.

### Fixed — every `/ideate` and `/stridify` bash step runs on its own, and OpenCode no longer rewrites them (D318)

- **OpenCode rewrote the `--goal` and audit-stamp fragments.** Its command expansion replaces every dollar-sign-plus-digit in a command template with the user's arguments (escaping it does not help), so the awk positional fields in `stridify.md` became the requirements path and `--goal`: `GOAL_INDEX` and `SOURCE_SHA` came out empty. Neither command file contains such a sequence any more. The goal tuple is split by the new `sti_goal_fields` (`Sti-GoalFields` in `filename.ps1`), the seam listing by `read`, and the SHA-256 by `python3` `hashlib`.
- **Fragments assumed one long-lived shell.** OpenCode's bash tool starts a new process per call, and `filename.sh` / `draft.sh` turn on `set -u`, so `/ideate` Step 3 aborted on `CONTINUE_PATH: unbound variable`. Each command now states the rule once ("Every bash call is a fresh shell"), and every fragment finds and sources its own helper, starts from `# Carried forward:` values it checks, and prints `carry: NAME=value` lines for later steps. The prose-only re-checks (`/ideate` Step 7, `/stridify` 8c) and the start-fresh draft discard are fenced fragments now, and the subagent's JSON goes to `.stride/stridify-subagent-output.json` with the `write` tool instead of through a shell variable.
- **`<plugin-root>` is gone.** Each fragment resolves the helper directory itself: the project install (`.opencode/stride-ideation/lib` at the git toplevel), then the global install, then a `stride-opencode-ideation` checkout — never a path from an argument or the environment, and never a user project's own `lib/`. The saved retry-exhaustion prompt names the resolved absolute directory.
- **New `lib/test-command-templates.sh`** lints both commands, expands them the way OpenCode does, runs every fragment in a fresh `bash --noprofile --norc -u` chained through its `carry:` lines, and checks the resolver; `lib/test-command-templates.ps1` mirrors the lint. `lib/test-stridify-retry.ps1` now reads its retry-schedule sentinels from `commands/stridify.md` instead of a skill file that does not exist.

### Fixed — commits contain only the artifact, and subagents and questions use OpenCode's real tools (D319)

- **Commits swept up the user's staged work.** `/ideate` Step 9 and `/stridify` Step 8d ran `git add <path>` then a plain `git commit`, which commits everything already staged. Both now commit with the artifact as a pathspec (`git --literal-pathspecs commit -m … -- <path>`), so other staged changes stay staged, and a path containing `*` or a leading `:` matches only itself. New `lib/test-commit-scope.sh` and `.ps1` run the real fragments in repos with unrelated work staged.
- **Subagents were dispatched by @-mention.** In OpenCode only a user's own prompt turns `@name` into an agent call; a bare `@requirements-decomposer` in `/stridify` was instead resolved when the command expanded, before validation and the auth preflight. The commands, the skill and `AGENTS.md` now say to call the `task` tool with `subagent_type` `requirements-reviewer` / `requirements-decomposer`, and `lib/test-command-templates.sh` / `.ps1` fail on any bare `@<agent>` in a command body.
- **The question tool is named.** Every "question UI" reference is now OpenCode's `question` tool, with a plain-text fallback for clients that do not provide it; the premortem no longer asks for an "Other" option, which the tool adds itself.

### Fixed — the ideation skill actually autosaves, and `.stride/` ignores itself (D320)

- **The documented per-round autosave never ran.** `/ideate` said the skill saved the draft after every round, but `SKILL.md` never mentioned `draft_path`, so nothing was saved and an interrupted session lost every answer. `SKILL.md` now has an **Autosave** section: after every round the draft (sections plus a round-state header) is written to `draft_path` with the `write` tool, and a non-empty draft is loaded with the `read` tool at round 1. Autosave adds no question and lowers no gate.
- **Drafts showed up in `git status` in user repositories.** `.stride/` was only ignored by this repo's own `.gitignore`. The new `sti_scratch_dir` (`Sti-ScratchDir`) creates `.stride/` with a `.stride/.gitignore` containing `*` when that file is absent — never touching the user's `.gitignore`, never writing one outside a directory named `.stride`, refusing a symlinked `.stride/`, and, inside a git work tree, refusing unless git really ignores the draft (an existing `.stride/.gitignore` that re-includes it, or an already-tracked draft, fails closed). `/ideate` Step 4d calls it, and `sti_draft_save` uses it for its parent directory. `sti_draft_find` (`Sti-DraftFind`) no longer offers a symlinked draft, or inside a git work tree one git does not ignore, for resume — so resuming never rewrites a tracked old draft.
- **`sti_draft_save` / `Sti-DraftSave` accept the draft on stdin** (the pipeline in PowerShell) when no content argument is given, byte for byte, so prose never has to be shell-quoted; the argument form still works. `Sti-DraftSave` now writes UTF-8 without a BOM, matching the bash output.

### Fixed — the seam advisory, `--goal` and the validators agree with each other (D321)

- **The `--goal` advisory could recommend a flag that then failed.** `/stridify` Step 2 counted seams as the max of numbered items, bullets and `###` headings, but `sti_extract_seams` only understood numbered `<N>. **Name**` items, so four bulleted seams advised `--goal` and then resolved to "section is empty". There is now one seam definition, shared by the advisory count, `--goal` resolution and prompt scoping: top-level numbered bold items, else top-level `- **Name**` bullets, else `### Name` headings (one shape per section, so a numbered list's secondary bullets never count, and a nested numbered sub-list under bulleted seams never takes over). `sti_scope_doc_to_seam` indexes the same items, so an unaddressable item can no longer shift which seam is kept. `filename.ps1` has the same logic (`Sti-ExtractSeams`, `Sti-ScopeDocToSeam`).
- **`validate_batch.py` accepted malformed tasks.** A task with no title or type, a task typed `goal`, and a stray root `tasks` key next to `goals` now fail, each with an error naming the JSON path. The command no longer counts the validator's checks ("five named checks"); it lists them.
- **The seven-section gate is scripted.** New `lib/check_sections.py` matches level-2 headings case-insensitively (so `Success Metrics` and `Success metrics` both pass), ignores headings inside code fences, and lists every missing section; `/stridify` Step 2.3 runs it instead of a model-followed `grep`. Tested by new `lib/test-check-sections.sh` and `.ps1`.

### Added — `/stridify --batch <path>` ships an existing batch without decomposing again (W2191)

- After a declined approval gate, a failed POST or a retry-exhausted run, the batch JSON on disk was the recovery artifact, but the only way to ship it was a hand-written authenticated `curl` — exactly where tokens leak into shell history and transcripts — or re-running `/stridify`, which decomposes again into a different batch. New Step 1b: `--batch` (also `--batch=<path>`) validates the file, warns that re-shipping creates duplicates, shows the Step 8.5 preview and approval gate (honoring `--yes`), and ships through `lib/ship.sh`. Before the preview, the new `lib/ship.sh --check-payload` refuses a file that carries the configured API token anywhere (including `decomposition_notes`, which the POST strips but the preview prints), so a pasted batch can never put the token on screen. It commits nothing, never rewrites, drift-checks or re-stamps the file, accepts a hand-written batch without the audit fields, and refuses `--goal` or a requirements-doc path alongside it. The decline message, the Step 7.5 recovery README and summary, and the Step 9 recovery prose now point at it; the usage line, frontmatter description and README list it.

### Fixed — the Windows path reaches parity (D322)

- **New `lib/ship.ps1`**, the PowerShell twin of `lib/ship.sh`, with the same modes (`--check-auth`, `--check-payload <batch.json>`, `<batch.json>`), messages and exit codes. It reads auth through `lib/read_auth.py` (never from an argument), POSTs in-process with `System.Net.Http.HttpClient` — the header set on the request object, redirects never followed, no exception on a non-2xx — prints every body verbatim but token- and `Bearer`-scrubbed, and removes its temp files in a `finally` block. New `lib/test-ship.ps1` runs it against a local `HttpListener` (no network) across every status branch. `lib/run_smoke_test.ps1 -Live` now ships through it instead of its own `Invoke-RestMethod` call.
- **`lib/ship_support.py`** now holds the scrub, token-check, strip and render logic both ship scripts share, so the bash and PowerShell versions cannot drift; `lib/ship.sh` calls it with the token on stdin, as before. The token-in-payload check fails closed in both scripts: only a definite "not found" lets the POST proceed, and a check that cannot run refuses with "could not check …; nothing was shown or sent".
- **`ship.ps1` keeps the token out of PowerShell's own logs too**: it never binds the token to a cmdlet or function parameter (Module Logging records those), builds the header with a `::new()` call, turns off `Set-PSDebug`, and pipes the token to python as UTF-8 without a BOM. A static test in `test-ship.ps1` enforces the first rule.
- **Every non-ASCII `lib/*.ps1` is saved as UTF-8 with a BOM.** Windows PowerShell 5.1 reads a BOM-less script in the ANSI code page, where an em dash inside a string ends the literal early — `ship.ps1`, `run_smoke_test.ps1`, `test-ideate-input.ps1` and `test-stridify-per-goal.ps1` failed to parse there. `test-ship.ps1` now parses every `lib/*.ps1` the way 5.1 reads it.
- **`--goal 01` resolved in bash but not in PowerShell.** `Sti-ResolveGoal` compared the index as a string; it now compares numerically like `sti_resolve_goal`, with `01` / `1` / `002` / slug / out-of-range cases in both `test-filename` suites.
- **Both commands state the Windows requirement**: the fragments are bash, so on Windows OpenCode must run Git Bash (or WSL); `/stridify` documents `ship.ps1` as its PowerShell route for shipping. (`lib/test-stridify-retry.ps1`, which had failed since v0.1.0, was fixed under D318.)

### Fixed — agent prompts and documentation no longer contradict themselves (W2192)

- **The decomposer both granted and denied codebase access.** Its frontmatter enables `read` and `grep` while its text said it had no codebase access and must never invent paths, yet every example used invented `lib/app/...` paths. It now MAY read and grep the project the doc names to ground `key_files`, marks any unconfirmed path as `proposed` in its note, treats everything it reads as data, never reads secret-bearing files, and never puts a credential in its output; the examples' paths are labelled as placeholders. `/stridify` Step 7 says the same, and Step 8a now runs `ship.sh --check-payload` on the decomposer's output, so output carrying the API token is refused before anything is written, committed or previewed.
- **JSON examples that did not parse.** The decomposer's Example 3 carried `// ...` comments and the reviewer's output schema used `"a" | "b"` unions — a model copying either would emit invalid JSON. Every ```json block in both agent files now parses, the allowed values moved to a list after the schema, and `lib/test-command-templates.sh` / `.ps1` check it (with a strict parser on pwsh 7, whose `ConvertFrom-Json` accepts comments).
- **The reviewer's examples contradicted its own rule**: an unmeasurable metric was `blocking` and a goal/non-goal contradiction `advisory`; they are now the other way round, and it says "All five checks", not three.
- **`lean` was described as byte-for-byte v0.3.0**, which stopped being true when the round recap, uncertainty path, autosave and challenge gate reached every profile. `SKILL.md` and `/ideate` now describe lean by what it runs and omits. `SKILL.md` is the single home of the question loop (it and `/ideate` no longer point at each other), and its description is cut from 1,092 to 302 characters — the triggers only.
- **`--continue=<path>`** is documented and parsed like `--continue <path>`; a missing value (`--continue=`, a trailing `--continue`, or `--continue` before another flag) is an error instead of a silent fresh session. Both `test-ideate-input` mirrors cover it.
- **Stale platform references purged** from lib headers and test comments (`/stride-ideation:*` command names, the removed `/decompose` and `/ship`, `stride-ideation-*` skill names, a Claude Code "Agent tool"), and the retry wording no longer ties overload to Anthropic: an HTTP 529 or an `overloaded` error from whichever model provider OpenCode uses, or a network failure (the classification itself is unchanged).

## [0.4.1] - 2026-08-21

Documentation only. Nothing in the skills or the install path changed.

### Fixed

- **`lean` was the one profile in the README's summary line with nothing said about it.** The other three each name what they add; the default was listed bare, so the reader had to work out by subtraction what running without a profile actually gets them. It now states it outright — no profile-specific additions, the shared core alone.

## [0.4.0] - 2026-07-02

### Added — the six reduced-coverage PowerShell test mirrors brought to full assertion parity (W1504)

Six v0.1-era PowerShell mirrors were slimmed smoke versions of their bash twins, so Windows runs could pass while regressions the bash suites catch slipped through. All six now match their twins' assertion lists 1:1 (same labels, same order): `test-drift-check.ps1` 3→10, `test-stridify-fallback.ps1` 4→16, `test-stridify-per-goal.ps1` 13→21, `test-ship-helpers.ps1` 9→13, `test-validate-batch.ps1` 6→15, and `test-filename.ps1` 16→22 (the four extra ps1-only slugify assertions are kept and documented in the header). No exclusions were needed — the bash twins' inline reference implementations of stridify.md prose (the Step 7.5 fallback flow, `--goal` arg parsing, slug and commit-message composition) were translated faithfully with three-way sync warnings, replacing the fallback mirror's old reduced-scope disclaimer; two previously vacuous assertions (fallback first-file-unchanged, ship-helpers on-disk-unchanged) are now real content/hash comparisons; and the ship-helpers mirror gains the token-never-in-stderr security regression guard. The bash suites are byte-identical and all green; every mirror runs via the documented `pwsh -File` form. (Known pre-existing, out-of-scope: `test-stridify-retry.ps1` stage 10 greps a stale skill path and fails at HEAD — follow-up material.)

### Fixed — stale platform references purged from stridify and the lib helpers (W1503)

Auth-file resolution is now documented and implemented OpenCode-first: `commands/stridify.md` Step 3 and both smoke runners resolve the project directory via the same three-tier chain the companion `stride-opencode` plugin uses — `${OPENCODE_PROJECT_DIR:-${CLAUDE_PROJECT_DIR:-$PWD}}` (with the PowerShell if/elseif equivalent) — keeping `CLAUDE_PROJECT_DIR` as an explicitly-labeled compat fallback so Claude Code sessions resolve identically to before. The Python docstrings no longer cite the pre-merge decompose/ship commands (`strip_audit_fields.py` and `validate_batch.py` now reference `/stridify` with its real step anchors, in this port's bare command form), `run_smoke_test.sh`'s header names the `/stridify` pipeline, `test-stridify-per-goal.ps1`'s header names the `/stridify` command's `--goal` flow instead of the nonexistent Copilot skill, and `fixtures/SMOKE-TEST-NOTE.md`'s live-mode comment moved in lockstep with the new Step 3 chain. All suites and the smoke test stay green.

### Fixed — calibration fixtures upgraded to the current hard-gate shapes (W1502)

The three older fixture requirements docs (dark-mode-toggle, notifications-system, replace-test-suite) predated the shape gates: unranked Assumptions with no riskiest marker and Success metrics with no leading/lagging split — so anyone calibrating against them produced documents that fail the skill's own hard gate. All three now match the saved-filters exemplar and the SKILL.md gate rules: Assumptions ranked highest-to-lowest risk with the exemplar's italicized intro line, exactly one `(R)` marker, per-entry `(high)`/`(medium)`/`(low)` confidence ratings, and premortem failure-mode content in each riskiest entry (existing entries minimally inverted, not rewritten); Success metrics classified under the bold leading/lagging sub-labels with every existing metric preserved. The SHA ripple was handled completely — all three batch JSON `source_spec_sha256` stamps recomputed (batch contents otherwise untouched) and `lib/test-stamping.sh`'s recorded dark-mode constant updated per its own instructions — so `drift_check.py` stays clean on all pairs, all validators pass, and the smoke suite stays 14/0. fixtures/README.md now states the pairs comply with the current shapes and qualifies the copied-from-upstream claim (upstream still carries the pre-gate shapes).

### Fixed — ideation-flow content drift against the canonical skill (D102)

Three drifts against canonical v0.10.0 restored, each byte-identical to the upstream wording while keeping the port's OpenCode adaptations intact. The `commands/ideate.md` prose placed the lean-startup MVP section "after `## Open questions`", contradicting its own Step 6 template order (Sketch → Open questions → Design challenge) — it now says "after `## Design challenge`", matching both canonical and the template. Two advertised-mandatory uncertainty-path escape hatches were missing from the skill: the premortem forcing-question example now lists the standard "I'm not sure — propose candidates" option, and the Round 5 section regained canonical's paragraph stating Q1–Q4 each carry it. Three dead cross-references citing the nonexistent `command/` (singular) directory now cite `commands/`.

### Fixed — Windows installer break, manual-install AGENTS.md clobber, and marker-matching drift (D103)

Three installer-surface defects plus one the fix exposed. `install.ps1`'s copy loop used three-argument `Join-Path` (PowerShell 6+ only), so the documented Windows install failed outright on stock PowerShell 5.1 — now the nested two-argument form, preserving the wildcard contents-copy that keeps re-installs idempotent. The README's manual-install steps told users to `cp` the plugin AGENTS.md over their own unconditionally, contradicting the D88 preservation guarantee advertised above it — now a guarded copy for missing files plus a managed-block append alternative and a pointer to `./install.sh`. `install.ps1`'s marker detection used a raw substring search that could silently truncate user content when marker text appeared mid-line in prose; it now uses whole-line exact matching mirroring `install.sh`'s `grep -nxF` (the strictly safer direction), with the known CRLF edge documented in both scripts. En route, the double-install verification exposed a pre-existing macOS bug: the refresh path ran `head -n 0` (illegal on BSD head) whenever the managed block starts at line 1 — the exact state a fresh install produces — so every re-install failed on macOS; now guarded. Both installers exercised end to end: double install, pre-existing user file, mid-line marker, and orphaned-BEGIN cases all preserve user content.

### Fixed — shipped --input and --yes flags surfaced on every usage surface (D101)

Two fully implemented, regression-tested flags were documented nowhere a user would look. `/ideate`'s `--input <path>` (seed draft sections from a freeform brain-dump file — read-only; never committed) now appears in the command's frontmatter description, its Usage line, and its Step 1 summary, in the README usage block (with an inline explanation mirroring the `--goal` precedent), and in the AGENTS.md command table and workflow sequence. `/stridify`'s Usage line now reads token-for-token identical to its own usage-error string (`[--goal <name|index>] [--yes]`), and the flag appears in the README block ("`--yes` (alias `--auto-approve`) bypasses the preview-and-approval gate for scripted, non-interactive runs") and both AGENTS.md surfaces. `--auto-approve` is documented only as an alias, matching the Usage-string convention; no parsing logic changed.

### Fixed — fixtures docs copied from the Copilot port (D100)

`fixtures/README.md` was the Copilot sibling's README: it named `stride-copilot-ideation`, told users to activate a `stride-ideation-stridify` skill that does not exist here, and cited `skills/stride-ideation-stridify/SKILL.md` — a nonexistent path. `fixtures/SMOKE-TEST-NOTE.md` carried the same staleness plus a dead pointer to a README section this repo never had and a bare `CLAUDE_PROJECT_DIR` auth reference. Both docs are rewritten for this plugin: the README names `stride-opencode-ideation`, frames verification around the `/ideate` and `/stridify` commands in an OpenCode session, and points the stamping-pipeline sentence at `commands/stridify.md`; the smoke-test note's Stage 5 row cites the real response-rendering location (`commands/stridify.md` Step 10), the interactive-flow coverage describes the actual human-driven `/ideate` → `/stridify` run, and the live-mode comment states the port's real auth resolution (`${CLAUDE_PROJECT_DIR:-$PWD}/.stride_auth.md`, matching Step 3). The v0.3.0 challenge-gate section is preserved byte-identical (its `.ps1` mirror references are correct — this port ships full PowerShell mirrors), no fixture files were renamed, and the smoke test still passes 14/0.

### Fixed — wrong OpenCode tool names and implicit subagent dispatch (D99)

The AGENTS.md Tool Name Mapping table pointed five of seven rows at tools OpenCode doesn't have (`read_file`, `grep_search`, `shell`, `edit_file`, `write_file`), and the wrong vocabulary had propagated into both command bodies and the requirements-reviewer agent body — the literal strings an executing agent would try to invoke, so the two entry-point commands could not be followed as written. Everything now uses the real OpenCode names (`read`, `grep`, `glob`, `bash`, `edit`, `write`), proven by the port's own agent frontmatter; prose uses of the word "shell" and the historical CHANGELOG vocabulary record are untouched. The commands' dispatch instructions now name the at-mention mechanism explicitly (`@requirements-reviewer` / `@requirements-decomposer`), mirroring the AGENTS.md workflow diagram.

## [0.3.0] - 2026-06-26

### Added

- **Challenge gate** — a mandatory, profile-independent design stress-test ported from the canonical `cheezy/stride-ideation` plugin. After the round-4 premortem (and the Round-5 MVP-design batch under `lean-startup`) and before the reviewer pass, `/ideate` runs a gate over the assembled draft with four components: (1) an **assumption-confidence audit** that rates every assumption `high`/`medium`/`low`; (2) a **blind-spot scan** for unstated dependencies, omitted stakeholders, untested edge cases, and failure modes the premortem missed; (3) **two distinct alternative approaches** to the proposed design; and (4) a **cost/risk/complexity/timeline trade-off comparison** against those alternatives. The gate is surfaced through OpenCode's question UI as a single multi-select decision with an explicit "Challenge nothing — write as-is" option, and is **advisory — it never blocks the write**. Confidence ratings fold into the `## Assumptions` entries in place; the blind spots, the two alternatives, and the trade-off table fold into a new optional `## Design challenge` section (not one of the seven hard-gated sections, and never surfaced in the round recap). It runs under every profile, including `--continue` sessions. Documented in `skills/stride-ideation/SKILL.md`, surfaced in `commands/ideate.md`, described in the README, and regression-guarded by a new `lib/test-challenge-gate.{sh,ps1}` unit suite, a Stage 6 check in both smoke runners, and a calibration fixture (`fixtures/2026-05-12T120300-saved-filters-challenge-gate-requirements.md`).

## [0.2.1] - 2026-06-22

### Fixed

- **The installer no longer overwrites an existing `AGENTS.md`.** Previously `install.sh` and `install.ps1` unconditionally copied the bundle `AGENTS.md` over the destination, silently destroying a user-authored `AGENTS.md` in project mode. The installer now confines its content to an idempotent, clearly delimited managed block (`<!-- BEGIN stride-ideation -->` … `<!-- END stride-ideation -->`): a fresh file is created with the block, an existing file keeps all of its content with the block appended or refreshed in place, and re-running the installer never duplicates the guidance. A malformed/orphaned marker (a `BEGIN` with no following `END`) appends rather than truncating, so user content is never lost. `install.sh` and `install.ps1` behave identically (verified byte-for-byte across fresh, existing, re-run, no-trailing-newline, and malformed-marker scenarios). The destination is only ever pattern-matched, never sourced or evaluated. README documents the behavior.

## [0.2.0] - 2026-06-17

Human-interaction improvements ported from [`cheezy/stride-ideation`](https://github.com/cheezy/stride-ideation) (G235) — the lower-friction, higher-confidence ideation flow, adapted to OpenCode.

### Added

- **Section-completeness round recap** — before every question round, a display-only recap of the seven hard-gated sections (solid/thin/empty) plus the round's target sections. Never an extra question; never changes the gate, round order, or per-round question budget.
- **"I'm not sure — propose candidates" uncertainty path** — every gated-section and forcing question offers a first-class uncertainty option that flips into teaching mode (2–4 topic-tailored candidates with rationales). A candidate can never satisfy the hard gate without explicit human confirmation.
- **Profile recommendation** — when `--profile` is omitted, `/ideate` recommends a profile (recommended-first, `lean` default) before the rounds instead of silently defaulting. No recommendation runs when `--profile` is explicit; resolved-`lean` behavior is unchanged.
- **`--input <file>` brain-dump seed** — seed the session from a freeform notes file (read-only): it pre-fills draft sections and focuses the rounds on the gaps. Distinct from `--continue`; the input file is never modified, moved, or committed, and all gates still run.
- **Intra-session draft autosave & resume** — the in-progress draft autosaves to a gitignored `.stride/` scratch file after every round and is offered for resume on the next same-slug session; the scratch file is cleared after a successful commit. New `lib/draft.{sh,ps1}` helpers with `lib/test-draft.{sh,ps1}` suites.
- **Advisory reviewer findings as an explicit decision** — the `requirements-reviewer` findings are surfaced to the human as a single multi-select decision (with an explicit "Address none — write as-is") feeding the at-most-one refinement round. A clean approval shows no prompt; the reviewer never blocks the write.
- **Stridify preview + approval gate** — before the `POST /api/tasks/batch`, `/stridify` renders the decomposed goal/task tree and requires explicit human approval; `--yes` / `--auto-approve` bypasses the gate for scripted use. On decline, the committed batch JSON is left on disk and no POST is attempted. New `lib/test-stridify-preview.{sh,ps1}` suites.

### Notes

- Protocol content stays faithful to the Claude Code source; these are interaction-surface improvements only. Platform adaptations: OpenCode's question UI (never Claude Code's `AskUserQuestion`), OpenCode tool vocabulary, and `.ps1` Windows-parity mirrors for every new `.sh`.

## [0.1.0] - 2026-06-05

Initial release — OpenCode port of [`cheezy/stride-ideation`](https://github.com/cheezy/stride-ideation) (Claude Code).

### Added

- **`commands/ideate.md`** native `/ideate` command — drives the round-based ideation loop and commits a timestamped requirements markdown document. Supports `--continue <path>` and `--profile <lean|product|discovery|lean-startup>`.
- **`commands/stridify.md`** native `/stridify` command — validates a requirements doc, preflights `.stride_auth.md`, dispatches the decomposer, stamps `source_spec` + `source_spec_sha256`, commits a sibling batch JSON, and POSTs to `/api/tasks/batch`. Supports `--goal <name|index>` and the four-layer resilience model (preflight advisory, per-surface dispatch, bounded retry with backoff, prompt-file fallback).
- **`stride-ideation`** skill — the protocol contract: the seven hard-gated sections, the shape requirements on Assumptions and Success Metrics, the round structure / framing checkpoint / premortem, the four profiles, and the terminal state.
- **`requirements-reviewer`** subagent (OpenCode `mode: subagent`) — advisory, report-only gap review of a draft requirements document.
- **`requirements-decomposer`** subagent — turns a committed requirements document into a single fenced batch JSON matching `POST /api/tasks/batch`.
- **`lib/`** helper suite — `validate_batch.py`, `drift_check.py`, `read_auth.py`, `strip_audit_fields.py`, `filename.{sh,ps1}`, `run_smoke_test.{sh,ps1}`, and the `test-*.{sh,ps1}` suite (bash + PowerShell mirrors for cross-platform parity).
- **`fixtures/`** — three requirements + batch calibration pairs plus README and SMOKE-TEST-NOTE, exercised by the smoke test.
- **`AGENTS.md`** context file, `install.sh` / `install.ps1`, `.gitignore`, and `LICENSE`.

### Notes

- Ported faithfully from the Claude Code source (via the stride-gemini-ideation sibling). Protocol content (sections, rounds, premortem, profiles, resilience model) is preserved verbatim. Platform adaptations only: native OpenCode commands in the plural `commands/` directory, OpenCode tool-name vocabulary (`read_file` / `grep_search` / `glob` / `shell` / `edit_file` / `write_file` / `@agent-name`), `$ARGUMENTS` arguments, OpenCode `mode: subagent` agent frontmatter, and inline option comparisons (OpenCode has no preview-pane tool).
- **No TypeScript plugin** — ideation has no lifecycle hooks, so there is no `package.json`/`src/` plugin and no `"plugin"` entry to add to `opencode.json`. The companion [`stride-opencode`](https://github.com/cheezy/stride-opencode) extension covers the task lifecycle.
