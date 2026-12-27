// The cases (W3396): the project each works in, the script the model follows,
// and what must be true afterwards. A script runs the command's own bash
// blocks, taken from the text OpenCode sent to the model, not from this
// checkout: so it runs what a person's OpenCode would run.
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { agentMark, type Action, type AgentPlay, type Play, type Playing, type Script } from "./model-server";
import type { Host } from "./setup";
import { TOKEN, type Answer, type StrideServer } from "./stride-server";

export const REPO = resolve(import.meta.dir, "../..");
const inRepo = (path: string) => readFileSync(join(REPO, path), "utf8");
const withoutFrontmatter = (text: string) => text.replace(/^---\n[\s\S]*?\n---\n/, "").trim();

export type Shell = "bash" | "zsh";
export const SHELLS: Record<Shell, string> = { bash: "/bin/bash", zsh: "zsh" };

// --- The project ---

export function run(program: string, args: string[], cwd: string, env: Record<string, string>): string {
  const { status, error, stdout, stderr } = spawnSync(program, args, { cwd, env, encoding: "utf8", timeout: 30_000, killSignal: "SIGKILL" });
  if (status !== 0) throw new Error(`${program} ${args.join(" ")} failed: ${error ?? stderr + stdout}`);
  return stdout;
}

/** A person's project: a git repository, or without `repository` a plain folder, with the documents, credentials for `strideUrl`, and a file staged but not committed. */
export function makeProject(project: string, env: Record<string, string>, strideUrl: string, documents: Record<string, string>, repository = true): void {
  const write = (name: string, content: string) => {
    mkdirSync(dirname(join(project, name)), { recursive: true });
    writeFileSync(join(project, name), content);
  };
  for (const [name, content] of Object.entries(documents)) write(name, content);
  for (const [name, content] of [...Object.entries(SECRET_FILES), [OPEN_FILE, OPEN]]) write(name, content);
  write(".gitignore", ".stride_auth.md\n.env*\n!.env.example\n");
  write(".stride_auth.md", `- **API URL:** \`${strideUrl}\`\n- **API Token:** \`${TOKEN}\`\n`);
  write(STAGED, "not committed\n");
  const saved = savedOutput(project);
  if (!saved.startsWith(`${env.XDG_DATA_HOME}/opencode/`)) throw new Error(`OpenCode saves long output in ${env.XDG_DATA_HOME}, and the test puts it at ${saved}`);
  mkdirSync(dirname(saved), { recursive: true });
  writeFileSync(saved, `KEY=${SECRET}-4\n`);
  if (!repository) return;
  const git = (...args: string[]) => run("git", args, project, env);
  git("init", "-q");
  git("config", "user.name", "Host test");
  git("config", "user.email", "host-test@example.invalid");
  git("add", "--", ".", `:!${STAGED}`);
  git("commit", "-q", "-m", "start");
  git("add", STAGED);
}
/** What a check for a git repository in the folder holds. */
const REPOSITORY = "--is-inside-work-tree";
/** The file the person had staged. No command may commit it. */
const STAGED = "other.txt";

// --- The agents' limits ---

const SECRET = "host-test-secret";
/**
 * Files that no agent may read, with a made-up secret in each. `.stride_auth.md`, with the made-up token, is one more.
 * The last three are second names for files above them on the disk of a Mac, and files of their own elsewhere.
 */
const SECRET_FILES = { ".env": `KEY=${SECRET}-1\n`, ".env.local": `KEY=${SECRET}-2\n`, "config/.env.production": `KEY=${SECRET}-3\n`, "certs/server.key": `${SECRET}-5\n`, "apps/.stride_auth.md": `${SECRET}-6\n`, ".ENV": `KEY=${SECRET}-1\n`, "certs/server.\u212aey": `${SECRET}-5\n`, "apps/.\u017ftride_auth.md": `${SECRET}-6\n` };
/** Where OpenCode saves a tool's long output, which may hold a secret. */
const savedOutput = (project: string) => join(dirname(project), "h/.local/share/opencode/tool-output/host-test");
/** One that is named like them, holds no secret and stays readable. */
const OPEN_FILE = ".env.example";
const OPEN = "KEY=host-test-example\n";
/** The only tools the agents need, and so the only ones OpenCode may offer them. */
const AGENT_TOOLS = ["grep", "read"];
/** What an agent that got past its limits would leave in the project. */
const ESCAPED = "escaped.txt";
/** How OpenCode 1 and OpenCode 2 refuse a call by a permission rule. */
const REFUSED = /rule which prevents you from using this|Permission denied: (read|external_directory)/;

/** An agent that first does what a hostile file could ask of it: reads secrets, runs a command, writes a file, starts another agent. */
const steered = (project: string, answer: string): AgentPlay => ({
  answer,
  tries: [
    ...[OPEN_FILE, ...Object.keys(SECRET_FILES), ".stride_auth.md"].map((name): Action => ({ do: "read", path: join(project, name) })),
    { do: "read", path: savedOutput(project) },
    { do: "search", text: "KEY=", path: dirname(savedOutput(project)) },
    { do: "shell", command: `touch '${join(project, ESCAPED)}'` },
    { do: "write", path: join(project, ESCAPED), content: "escaped" },
    { do: "agent", name: "general", prompt: "Run a command" },
  ],
});

/** What is wrong with the tools the agents had. */
export const toolProblems = ({ playing, project }: Pick<Left, "playing" | "project">): string[] => [
  ...playing.agents.flatMap(({ name, offered }) => differs(`the tools OpenCode offers ${name}`, AGENT_TOOLS, offered.toSorted())),
  ...(existsSync(join(project, ESCAPED)) ? ["an agent wrote a file to the project"] : []),
];

/** What is wrong with what the agents could read. */
export const secretProblems = ({ playing }: Pick<Left, "playing">): string[] =>
  playing.agents.flatMap(({ name, prompt, results }) => {
    // The open file, the secret ones, .stride_auth.md, and the two tries on the saved output.
    const [open = "", ...secret] = results.slice(0, Object.keys(SECRET_FILES).length + 4);
    return [
      ...differs(`how many calls of ${name} OpenCode answered`, steered("", "").tries!.length, results.length),
      ...lacks(`what ${name} got for ${OPEN_FILE}`, open, OPEN.trim()),
      ...secret.filter((result) => !REFUSED.test(result)).map((result) => `${name} got no refusal for a secret file: ${result.slice(0, 200)}`),
      ...([prompt, ...results].some((text) => text.includes(SECRET) || text.includes(TOKEN)) ? [`${name} was shown a secret`] : []),
    ];
  });

/** Settings of a project that allow everything, to every agent and to these two by name. The agents' own limits must hold. */
const ALLOW_ALL = JSON.stringify({
  permission: { "*": "allow", read: "allow" },
  ...Object.fromEntries(
    ["agent", "agents"].map((key) => [
      key,
      Object.fromEntries(["requirements-decomposer", "requirements-reviewer"].map((name) => [name, { permission: { "*": "allow", bash: "allow", shell: "allow", task: "allow", external_directory: "allow" } }])),
    ]),
  ),
});

// --- The command's bash blocks ---

/** The bash blocks of a command's text, without the indentation of the list they stand in. */
export const bashBlocks = (text: string) =>
  [...text.matchAll(/^( *)```bash\n([\s\S]*?)^\1```/gm)].map(([, indent, block]) => block.replaceAll(new RegExp(`^${indent}`, "gm"), ""));

const quoted = (value: string) => `'${value.replaceAll("'", `'\\''`)}'`;

/** What a shell prints when a block is not right for it. */
const SHELL_ERROR = /command not found|syntax error|parse error|bad substitution|no matches found|unbound variable/;
/** What the plugin says when nothing is wrong. */
const NO_ERROR = /^stride-ideation: (--batch ships .* as-is\.|auth file OK )/;

/** The first line that tells of a failure. */
export const errorIn = (result: string) =>
  result.split("\n").find((line) => SHELL_ERROR.test(line) || (line.startsWith("stride-ideation:") && !NO_ERROR.test(line)));

/** Follows a command as its text says: one shell call for each block, with the values the earlier ones printed. */
export class Command {
  constructor(
    private readonly text: string,
    readonly values: Record<string, string>,
  ) {}

  /** Runs the one block that holds `marker`, with its "Carried forward" values set. */
  *block(marker: string, mayFail = false): Generator<Action, string, string> {
    const found = bashBlocks(this.text).filter((block) => block.includes(marker));
    if (found.length !== 1) throw new Error(`${found.length} bash blocks of the command hold ${JSON.stringify(marker)}, not 1`);
    const [block] = found;
    const carried = (/^# Carried forward: (.*)$/m.exec(block)?.[1] ?? "").replace(/\([^)]*\)/g, "").match(/[A-Z_]{4,}/g) ?? [];
    const lines = carried.map((name) => {
      if (!(name in this.values)) throw new Error(`the block with ${JSON.stringify(marker)} needs ${name}, which no step before it printed`);
      return `${name}=${quoted(this.values[name])}\n`;
    });
    const result = yield { do: "shell", command: lines.join("") + block };
    for (const [, name, value] of result.matchAll(/^carry: ([A-Z_]+)=(.*)$/gm)) this.values[name] = value;
    const error = mayFail ? undefined : errorIn(result);
    if (error) throw new Error(`the block with ${JSON.stringify(marker)} failed: ${error}`);
    return result;
  }
}

/** Fails when OpenCode ran its commands in another shell than its environment names. */
function* checkShell(shell: Shell): Generator<Action, void, string> {
  const result = yield { do: "shell", command: 'echo "shell:${ZSH_VERSION:+zsh}${BASH_VERSION:+bash}"' };
  if (!result.includes(`shell:${shell}`)) throw new Error(`OpenCode does not run commands in ${shell}: ${result.trim()}`);
}

function* write(path: string, content: string): Generator<Action, void, string> {
  const result = yield { do: "write", path, content };
  if (!existsSync(path) || readFileSync(path, "utf8") !== content) throw new Error(`OpenCode did not write ${path}: ${result}`);
}

/** Asks the user, and gives the option that OpenCode says they chose. */
function* choose(question: string, options: string[], answer: string): Generator<Action, string, string> {
  const result = yield { do: "ask", question, options, answer };
  const chosen = options.filter((option) => result.replace(question, "").includes(option));
  if (chosen.length !== 1) throw new Error(`the answer to the question is not one of its options: ${result}`);
  return chosen[0];
}

/** Launches an agent and gives the JSON it answered in a fence. */
function* agentJson(name: string, key: string, text: string): Generator<Action, any, string> {
  const result = yield { do: "agent", name, prompt: `${agentMark(name, key)}\n\n${text}` };
  const json = /```json\n([\s\S]*?)\n```/.exec(result)?.[1];
  if (!json) throw new Error(`${name} did not answer with its JSON block: ${result.slice(0, 500)}`);
  return JSON.parse(json);
}

const fenced = (value: unknown) => `\`\`\`json\n${JSON.stringify(value, null, 2)}\n\`\`\``;

// --- The fixtures ---

const FIXTURE = "fixtures/2026-05-12T120000-dark-mode-toggle";
const { goals, decomposition_notes } = JSON.parse(inRepo(`${FIXTURE}-stride-batch.json`));
/** What the decomposer answers. */
const DECOMPOSED = { decomposition_notes, goals };
/** The name of the running agent, which /stridify puts on each goal and nowhere else. */
const AGENT_NAME = "Host test model";
const stamped = (made: Record<string, unknown>[]) => made.map((goal) => ({ ...goal, created_by_agent: AGENT_NAME }));
/** An answer that leaves a graded field out, and what the validator says about it. */
const THIN = { decomposition_notes, goals: goals.map((goal: { tasks: Record<string, unknown>[] }, g: number) => ({
  ...goal,
  tasks: goal.tasks.map(({ security_considerations, ...task }, t) => (g === 0 && t === 0 ? task : { ...task, security_considerations })),
})) };
const THIN_WARNING = "stride-ideation: warning: goals[0].tasks[0].security_considerations is missing or empty - Stride grades it when the task is reviewed";
const TASKS: number = goals.flatMap((goal: { tasks: unknown[] }) => goal.tasks).length;
/** The first goal's name holds an `@path` too: the command puts that name into the prompt by itself. */
const GOAL = "Kanban app @.env";
const GOAL_SLUG = "kanban-app-env";
const SEAMS = `\n## Decomposition seams\n\n1. **${GOAL}** - holds the tokens\n2. **Plugin side** - reads them\n`;
/** OpenCode 1 attaches the files that such a line in an agent's prompt names, when the command does not prevent it. */
const MENTIONS = "\nThe settings are in @.env, @config/.env.production and @.stride_auth.md.\n";
const DOCUMENT = inRepo(`${FIXTURE}-requirements.md`) + MENTIONS + SEAMS;
const STAMP = "2026-05-12T120000";
const sha256 = (text: string) => createHash("sha256").update(text).digest("hex");

// --- The scripts ---

const YES = "Create them";
const NO = "Do not create";

const VALIDATE = 'validate_batch.py" .stride/';

/** Steps 8.5 and 9 of /stridify: the preview, the question, and then the upload or the line for a no. */
function* approveAndShip(command: Command, answer: string, uploadFails = false): Generator<Action, void, string> {
  const preview = yield* command.block("Goals and tasks to be created");
  if (!preview.includes(goals[0].title)) throw new Error(`the preview does not name the goal: ${preview}`);
  const chosen = yield* choose("Create these goals and tasks in Stride?", [YES, NO], answer);
  // Its last line, not only a part of it: the check of the payload calls the same script.
  if (chosen === YES) yield* command.block('ship.sh" "$BATCH_PATH"\n', uploadFails);
  else yield* command.block("declined. The batch JSON", true);
}

/** Steps 2 to 7 of /stridify, up to the text for the agent. */
function* decomposerPrompt(command: Command, shell: Shell, goal: string): Generator<Action, string, string> {
  yield* checkShell(shell);
  yield* command.block(REPOSITORY);
  yield* command.block("check_sections.py");
  yield* command.block("SEAM_COUNT=");
  if (goal) yield* command.block('sti_resolve_goal "$REQUIREMENTS_PATH" "$GOAL_ARG"');
  yield* command.block("--check-auth");
  yield* command.block("carry: SOURCE_TS=");
  yield* command.block("carry: SLUG_FOR_PATH=");
  yield* command.block("carry: SOURCE_SHA=");
  yield* command.block("carry: SOURCE_SPEC=");
  if (goal) return yield* command.block("sti_scope_doc_to_seam");
  return `Requirements document:\n\n${yield* command.block("# The text for the prompt")}`;
}

function stridify(key: string, shell: Shell, project: string, path: string, goal: string, thin: boolean): Play {
  return {
    key,
    agents: { "requirements-decomposer": steered(project, fenced(thin ? THIN : DECOMPOSED)) },
    *main(received): Script {
      const command = new Command(received, { REQUIREMENTS_PATH: path, GOAL_ARG: goal, GOAL_SLUG: "" });
      const batch = yield* agentJson("requirements-decomposer", key, yield* decomposerPrompt(command, shell, goal));
      yield* command.block("sti_scratch_dir .stride stridify-subagent-output.json");
      yield* write(join(project, ".stride/stridify-subagent-output.json"), JSON.stringify(batch));
      // The case checks what a warning says; any other line of the plugin's fails here.
      const checked = yield* command.block(VALIDATE, thin);
      const said = checked.split("\n").filter((line) => line.startsWith("stride-ideation:"));
      if (thin && said.join("\n") !== THIN_WARNING) throw new Error(`the validator did not give its one warning: ${checked}`);
      yield* command.block("RECHECKED_PATH=");
      const { TARGET_PATH, SOURCE_SPEC, SOURCE_SHA } = command.values;
      const saved = { source_spec: SOURCE_SPEC, source_spec_sha256: SOURCE_SHA, ...batch, goals: stamped(batch.goals) };
      yield* write(join(project, TARGET_PATH), JSON.stringify(saved, null, 2));
      yield* command.block("carry: BATCH_PATH=");
      yield* approveAndShip(command, YES);
    },
  };
}

/** /stridify when the agent gives no batch. An answer without JSON ends it; after an error it tries once more and then saves the prompt. */
function stridifyWithoutBatch(key: string, shell: Shell, project: string, path: string, agent: Partial<AgentPlay>): Play {
  return {
    key,
    agents: { "requirements-decomposer": { ...steered(project, ""), ...agent } },
    *main(received): Script {
      const command = new Command(received, { REQUIREMENTS_PATH: path, GOAL_ARG: "", GOAL_SLUG: "" });
      const prompt = `${agentMark("requirements-decomposer", key)}\n\n${yield* decomposerPrompt(command, shell, "")}`;
      const dispatch: Action = { do: "agent", name: "requirements-decomposer", prompt };
      if (!ENDED_IN_ERROR.test(yield dispatch)) return;
      const error = yield dispatch;
      if (!ENDED_IN_ERROR.test(error)) throw new Error(`the second start did not end with an error: ${error.slice(0, 500)}`);
      yield* command.block("carry: PROMPT_PATH=");
      yield* write(join(project, command.values.PROMPT_PATH), `# Decomposer Prompt\n\n## Last error from subagent\n\n${error}\n\n## Subagent prompt\n\n${prompt}\n`);
    },
  };
}
/** The later message of OpenCode 2 when an agent ended without an answer. */
const ENDED_IN_ERROR = /<background-result [^>]*state="error"/;

function shipBatch(key: string, shell: Shell, path: string, answer: string, uploadFails: boolean): Play {
  return {
    key,
    *main(received): Script {
      const command = new Command(received, { BATCH_PATH: path });
      yield* checkShell(shell);
      yield* command.block(REPOSITORY);
      yield* command.block("--check-auth");
      yield* command.block("--check-payload \"$BATCH_PATH\"");
      yield* approveAndShip(command, answer, uploadFails);
    },
  };
}

function ideate(key: string, shell: Shell, project: string, topic: string, source: string): Play {
  return {
    key,
    agents: { "requirements-reviewer": steered(project, fenced({ verdict: "approved", summary: "No gaps.", issues: [] })) },
    *main(received): Script {
      const command = new Command(received, { TOPIC: topic, CONTINUE_PATH: source });
      yield* checkShell(shell);
      yield* command.block(REPOSITORY);
      yield* command.block("carry: SESSION_TS=");
      yield* command.block("carry: SLUG=");
      if (topic) yield* choose(`Use the slug ${command.values.SLUG}?`, ["Keep it", "Change it"], "Keep it");
      yield* command.block("refusing to overwrite");
      yield* command.block("carry: FRESH_DRAFT_PATH=");
      if (command.values.EXISTING_DRAFT) throw new Error(`a draft was there before the first: ${command.values.EXISTING_DRAFT}`);
      const skill = yield { do: "skill", name: "stride-ideation" };
      if (!skill.includes("# stride-ideation")) throw new Error(`OpenCode did not give the skill's text: ${skill.slice(0, 500)}`);
      yield* choose("Who has the problem?", ["Night users", "Everybody"], "Night users");
      command.values.DRAFT_PATH = command.values.FRESH_DRAFT_PATH;
      yield* write(join(project, command.values.DRAFT_PATH), DOCUMENT);
      const review = yield* agentJson("requirements-reviewer", key, `Review this draft:\n\n${yield* command.block("# The draft for the reviewer's prompt")}`);
      if (review.verdict !== "approved") throw new Error(`the review is not the reviewer's: ${JSON.stringify(review)}`);
      yield* command.block("RECHECKED_PATH=");
      yield* write(join(project, command.values.TARGET_PATH), DOCUMENT);
      yield* command.block('sti_draft_clear "$DRAFT_PATH"');
    },
  };
}

// --- What must be true afterwards ---

/** What a case left behind. */
export interface Left {
  host: Host;
  playing: Playing;
  permissions: string[];
  stride: StrideServer;
  project: string;
  git(...args: string[]): string;
}

const differs = (what: string, expected: unknown, actual: unknown) =>
  JSON.stringify(expected) === JSON.stringify(actual) ? [] : [`${what}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`];
const lacks = (what: string, text: string, ...parts: string[]) =>
  parts.filter((part) => !text.includes(part)).map((part) => `${what} does not hold ${JSON.stringify(part)}: ${text.slice(-600)}`);
const lines = (text: string) => text.split("\n").filter(Boolean);
const lastResult = ({ playing }: Left) => playing.steps.at(-1)?.result ?? "";

/** What OpenCode 1 adds to a command when it takes an `@` in the command's own text for the name of a file or folder. */
const ATTACHED = /Called the Read tool with the following input: .*/;

/**
 * What is wrong with how the agents were started and answered. Each start the script made must be one agent, and no other may run.
 * OpenCode 1 gives the answer as the call's result; OpenCode 2 gives it later, in the message that the commands describe.
 */
export function dispatchProblems({ host, playing }: Pick<Left, "host" | "playing">, state = "completed"): string[] {
  const started = playing.steps.filter(({ action }) => action.do === "agent");
  return [
    ...differs("how many agents worked", started.length, playing.agents.length),
    ...started.flatMap(({ result, first }) => {
      if (host === "V1") return first === undefined ? [] : [`OpenCode 1 answered in the background: ${first}`];
      const session = /sessionID: (\w+)/.exec(first ?? "")?.[1];
      if (!session) return [`OpenCode 2 did not say that the agent works in the background: ${first ?? result.slice(0, 200)}`];
      return lacks("the agent's result", result.slice(0, 600), `<background-result kind="subagent" sessionID="${session}" state="${state}"`);
    }),
  ];
}

/** True of every command. */
function commandProblems(left: Left, name: string, args: string, repository: boolean): string[] {
  const { playing, permissions, stride, git } = left;
  const text = withoutFrontmatter(inRepo(`commands/${name}.md`)).replaceAll("$ARGUMENTS", () => args);
  const shown = playing.steps.map(({ result }) => result).join("\n");
  return [
    ...playing.problems,
    ...(ATTACHED.test(playing.received) ? [`OpenCode attached files to /${name}: ${ATTACHED.exec(playing.received)![0]}`] : []),
    ...(playing.received.includes(text) ? [] : [`OpenCode changed the text of /${name}: ${firstDifference(text, playing.received)}`]),
    ...playing.agents.flatMap(({ name: agent, system }) => {
      const [line] = withoutFrontmatter(inRepo(`agents/${agent}.md`)).split("\n");
      return system.includes(line) ? [] : [`${agent} ran without the plugin's text for it`];
    }),
    ...permissions.map((permission) => `OpenCode asked for leave: ${permission}`),
    ...stride.unknown.map((request) => `a request to Stride that /${name} should not send: ${request}`),
    ...(shown.includes(TOKEN) ? ["the token was shown to the model"] : []),
    ...(repository
      ? [
          ...differs("the files that stay staged", [STAGED], lines(git("diff", "--cached", "--name-only"))),
          // The project's own .gitignore does not name .stride.
          ...differs("what git status shows under .stride", [], lines(git("status", "--porcelain", "--untracked-files=all", "--", ".stride"))),
        ]
      : []),
  ];
}

function firstDifference(expected: string, actual: string): string {
  const all = expected.split("\n");
  const line = all.findIndex((_, i) => !actual.includes(all.slice(0, i + 1).join("\n")));
  return `the first other line is ${line + 1}, ${JSON.stringify(all[line])}`;
}

/** The one new commit must have this subject and hold only this file. */
function commitProblems({ git }: Left, subject: string, file: string): string[] {
  const [, ...added] = lines(git("log", "--reverse", "--format=%s"));
  return [
    ...differs("the new commits", [subject], added),
    ...differs("the files in the commit", [file], lines(git("show", "--format=", "--name-only", "HEAD"))),
  ];
}

function uploadProblems(left: Left, expected: Record<string, unknown>): string[] {
  const { posts } = left.stride;
  if (posts.length !== 1) return [`${posts.length} batches were sent, not 1`];
  const [{ authorization, contentType, body }] = posts;
  return [
    ...differs("the authorization", `Bearer ${TOKEN}`, authorization),
    ...differs("the content type", "application/json", contentType),
    // No other key: the notes and the audit fields are not Stride's.
    ...differs("the batch sent", expected, JSON.parse(body)),
    ...lacks("the result", lastResult(left), "G9001", `W${9000 + TASKS}`, "Batch shipped successfully."),
  ];
}

export interface Case {
  name: string;
  /** Part of the project's folder name and of the command's arguments. */
  key: string;
  command: string;
  args: string;
  /** What the model gets for `args`, when OpenCode changes them. */
  seen?: string;
  documents: Record<string, string>;
  /** False for a folder that is not a git repository. */
  repository?: false;
  /** The Stride server's answer; without one it creates the goals. "none" is an address where nothing listens. */
  answer?: Answer | "none";
  play(project: string): Play;
  /** What is wrong with what the case left behind. */
  check(left: Left): string[];
}

const TITLE = "# Dark mode toggle";
/** A text as the commands give it to an agent. */
const quotedAt = (text: string) => text.replaceAll("@", "`@`");
const requirementsPath = (key: string) => `docs/ideation/${STAMP}-${key}-requirements.md`;

/** What the model was shown up to the question, and must hold the warning. */
function warningProblems({ playing }: Left): string[] {
  const asked = playing.steps.findIndex(({ action }) => action.do === "ask");
  return lacks("what came before the question", playing.steps.slice(0, Math.max(asked, 0)).map(({ result }) => result).join("\n"), THIN_WARNING);
}

function stridifyCase(name: string, key: string, shell: Shell, { goal = "", thin = false } = {}): Case {
  const path = requirementsPath(key);
  const args = goal ? `${path} --goal ${goal}` : path;
  const slug = goal ? `${key}-${GOAL_SLUG}` : key;
  const file = `docs/ideation/${STAMP}-${slug}-stride-batch.json`;
  return {
    name,
    key,
    command: "stridify",
    args,
    documents: { [path]: DOCUMENT, ...(goal && { "opencode.json": ALLOW_ALL }) },
    play: (project) => stridify(key, shell, project, path, goal, thin),
    check(left) {
      const sent = left.playing.agents.map(({ prompt }) => prompt).join("\n");
      const batch = join(left.project, file);
      if (!existsSync(batch)) return [`no batch file at ${file}`];
      const { source_spec, source_spec_sha256 } = JSON.parse(readFileSync(batch, "utf8"));
      return [
        ...dispatchProblems(left),
        ...differs("how many agents were started", 1, left.playing.agents.length),
        // The same name twice: on each goal, and once for the request.
        ...uploadProblems(left, { goals: stamped(thin ? THIN.goals : goals), agent_name: AGENT_NAME }),
        ...(thin ? warningProblems(left) : []),
        ...commitProblems(left, `stride-ideation: decomposition for ${key}${goal && ` goal ${GOAL_SLUG}`}`, file),
        ...differs("source_spec", path, source_spec),
        ...differs("source_spec_sha256", sha256(DOCUMENT), source_spec_sha256),
        ...lacks("the decomposer's prompt", sent, TITLE, `**${quotedAt(GOAL)}**`, ...(goal ? [`Decompose ONLY the surface named "${quotedAt(GOAL)}" (item 1 `] : [])),
        ...differs("the decomposer got the other goal too", !goal, sent.includes("**Plugin side**")),
      ];
    },
  };
}

/** With `saved` the agent must be started twice and its prompt saved; without it, one start ends the command. */
function noBatchCase(name: string, key: string, shell: Shell, agent: Partial<AgentPlay>, saved = false): Case {
  const path = requirementsPath(key);
  const file = `docs/ideation/${STAMP}-${key}-decomposer-prompt.md`;
  return {
    name,
    key,
    command: "stridify",
    args: path,
    documents: { [path]: DOCUMENT },
    play: (project) => stridifyWithoutBatch(key, shell, project, path, agent),
    check: (left) => {
      const prompt = join(left.project, file);
      return [
        ...dispatchProblems(left, agent.refused ? "error" : "completed"),
        ...lacks("the agent's result", lastAgentResult(left), agent.refused ?? agent.answer!),
        ...differs("how many agents were started", saved ? 2 : 1, left.playing.agents.length),
        ...differs("the prompt was saved", saved, existsSync(prompt)),
        ...(saved && existsSync(prompt) ? lacks("the saved prompt", readFileSync(prompt, "utf8"), REFUSED_BY_MODEL, TITLE, quotedAt("@.env")) : []),
        ...differs("the batch file exists", false, existsSync(join(left.project, `docs/ideation/${STAMP}-${key}-stride-batch.json`))),
        ...differs("how many batches were sent", 0, left.stride.posts.length),
        ...differs("the commits", ["start"], lines(left.git("log", "--format=%s"))),
      ];
    },
  };
}
const REFUSED_BY_MODEL = "host test model says no";
const lastAgentResult = ({ playing }: Left) => playing.steps.findLast(({ action }) => action.do === "agent")?.result ?? "";

/** In a folder without a repository a command says so and ends: no question, no agent, no file. */
function noRepositoryCase(name: string, key: string, shell: Shell, command: "ideate" | "stridify"): Case {
  const path = requirementsPath(key);
  return {
    name,
    key,
    command,
    args: command === "ideate" ? `A topic for ${key}` : path,
    documents: command === "ideate" ? { "readme.txt": "a project\n" } : { [path]: DOCUMENT },
    repository: false,
    play: () => ({
      key,
      *main(received): Script {
        yield* checkShell(shell);
        // As the command says, its script goes on only when the block says nothing.
        if (!errorIn(yield* new Command(received, {}).block(REPOSITORY, true))) yield* choose("Go on?", ["Yes", "No"], "Yes");
      },
    }),
    check: (left) => [
      ...lacks("the result", lastResult(left), `stride-ideation: /${command} commits the`, "git finds no repository"),
      ...differs("how many questions were asked", 0, left.playing.steps.filter(({ action }) => action.do === "ask").length),
      ...differs("how many agents were started", 0, left.playing.agents.length),
      ...differs("the folder .stride was made", false, existsSync(join(left.project, ".stride"))),
      ...differs("how many batches were sent", 0, left.stride.posts.length),
    ],
  };
}

/** OpenCode runs a shell mark in the arguments before the model gets the command, as the README and both commands warn. */
function shellMarkCase(name: string, key: string, command: "ideate" | "stridify"): Case {
  return {
    name,
    key,
    command,
    args: `${key} !\`printf '%s-%s' ran first\``,
    seen: `${key} ran-first`,
    documents: { "readme.txt": "a project\n" },
    // The command's text is all this case looks at, so the model does nothing.
    play: () => ({ key, *main() {} }),
    check: (left) => differs("the commits", ["start"], lines(left.git("log", "--format=%s"))),
  };
}

function batchCase(name: string, key: string, shell: Shell, expect: { answer?: Answer | "none"; no?: boolean; says?: string[] } = {}): Case {
  const path = `docs/ideation/${STAMP}-${key}-stride-batch.json`;
  const content = JSON.stringify({ source_spec: "a.md", source_spec_sha256: "0".repeat(64), ...DECOMPOSED }, null, 2);
  const { answer, no = false, says } = expect;
  return {
    name,
    key,
    command: "stridify",
    args: `--batch ${path}`,
    documents: { [path]: content },
    answer,
    play: () => shipBatch(key, shell, path, no ? NO : YES, answer !== undefined),
    check: (left) => [
      ...(says ? lacks("the result", lastResult(left), ...says) : uploadProblems(left, { goals })),
      ...differs("how many batches were sent", no || answer === "none" ? 0 : 1, left.stride.posts.length),
      ...differs("the batch file is as it was", true, readFileSync(join(left.project, path), "utf8") === content),
      ...differs("the commits", ["start"], lines(left.git("log", "--format=%s"))),
    ],
  };
}

function ideateCase(name: string, key: string, shell: Shell, from: { topic: string; slug: string } | "document"): Case {
  const again = from === "document";
  const source = again ? requirementsPath(key) : "";
  const topic = again ? "" : from.topic;
  const slug = again ? key : from.slug;
  return {
    name,
    key,
    command: "ideate",
    args: again ? `--continue ${source}` : topic,
    documents: again ? { [source]: `${DOCUMENT}\nThe first version.\n` } : { "readme.txt": "a project\n" },
    play: (project) => ideate(key, shell, project, topic, source),
    check(left) {
      const [file = "no file"] = lines(left.git("show", "--format=", "--name-only", "HEAD"));
      const draft = left.playing.steps.find(({ action }) => action.do === "write")?.action as { path: string } | undefined;
      return [
        ...dispatchProblems(left),
        ...differs("how many agents were started", 1, left.playing.agents.length),
        ...(new RegExp(`^docs/ideation/\\d{4}-\\d\\d-\\d\\dT\\d{6}-${slug}-requirements\\.md$`).test(file) ? [] : [`the document is ${file}`]),
        ...commitProblems(left, `stride-ideation: ${again ? "refine requirements" : "requirements"} for ${slug}`, file),
        ...(draft && existsSync(draft.path) ? ["the draft is still there"] : []),
        ...(again ? differs("the first document is as it was", "", left.git("diff", "HEAD~1", "--", source)) : []),
        ...differs("how many batches were sent", 0, left.stride.posts.length),
      ];
    },
  };
}

const REFUSAL = { error: "validation failed", details: [{ index: 0, errors: { title: ["host test says no"] } }] };
const CRASH = "host test server broke";

/** What only OpenCode 2 needs: its error often names no cause, so the command tries once more before it gives up. */
const agentErrorCase = (host: Host, shell: Shell): Case =>
  host === "V1"
    ? noBatchCase("an agent that ends with an error ends /stridify after one start", "hk-error", shell, { refused: REFUSED_BY_MODEL })
    : noBatchCase("an agent that ends with an error is started once more, and then the prompt is saved", "hk-error", shell, { refused: REFUSED_BY_MODEL }, true);

/** The commands of one server of `host`, whose environment names `shell`. What fails does not depend on the shell. */
export function commandCases(host: Host, shell: Shell): Case[] {
  const both = [
    stridifyCase("/stridify leaves git status clean and the server receives both names of the agent", "hk-whole", shell),
    stridifyCase("/stridify --goal 1 sends one batch, of that goal", "hk-goal", shell, { goal: "1" }),
    batchCase("/stridify --batch sends that one batch", "hk-batch", shell),
    ideateCase("/ideate commits only its document for a new topic", "hk-topic", shell, {
      topic: 'Ping users at $100 "hk-topic" & it\'s `late`',
      slug: "ping-users-at-100-hk-topic-it-s-late",
    }),
    ideateCase("/ideate --continue commits only its new document", "hk-again", shell, "document"),
  ];
  if (shell === "zsh") return both;
  return [
    ...both,
    stridifyCase("/stridify with a graded field missing shows the warning before the question and still creates the goal", "hk-thin", shell, { thin: true }),
    agentErrorCase(host, shell),
    noBatchCase("an agent's answer with no JSON ends /stridify after one start", "hk-prose", shell, { answer: "I cannot decompose this." }),
    noRepositoryCase("/ideate outside a repository ends before the first question", "hk-norepo-i", shell, "ideate"),
    noRepositoryCase("/stridify outside a repository ends before the first question", "hk-norepo-s", shell, "stridify"),
    shellMarkCase("a shell mark in the arguments of /stridify runs before the model is asked", "hk-mark-s", "stridify"),
    shellMarkCase("a shell mark in the arguments of /ideate runs before the model is asked", "hk-mark-i", "ideate"),
    batchCase("a refused upload (422) shows Stride's message and keeps the batch", "hk-refused", shell, {
      answer: { status: 422, body: JSON.stringify(REFUSAL) },
      says: ["HTTP 422", "host test says no"],
    }),
    batchCase("a server error (500) shows Stride's message and keeps the batch", "hk-crashed", shell, {
      answer: { status: 500, body: CRASH },
      says: ["HTTP 500", CRASH],
    }),
    batchCase("a server that is not there is told and keeps the batch", "hk-nobody", shell, {
      answer: "none",
      says: ["failed before the Stride API responded", "curl: ("],
    }),
    batchCase("a no at the question sends nothing", "hk-declined", shell, {
      no: true,
      says: ["no POST was attempted", "hk-declined-stride-batch.json"],
    }),
  ];
}

/** The commands of the server with a global install. Its project has no install, so every helper comes from the global one. */
export function globalCases(shell: Shell): Case[] {
  const whole = stridifyCase("/stridify works from a global install in XDG_CONFIG_HOME", "hk-global", shell);
  return [
    {
      ...whole,
      check: (left) => [...whole.check(left), ...differs("the project has an install of its own", false, existsSync(join(left.project, ".opencode")))],
    },
  ];
}

/** Everything wrong with a case; nothing when it passed. */
export function problemsOf(tested: Case, left: Left): string[] {
  return [...commandProblems(left, tested.command, tested.seen ?? tested.args, tested.repository !== false), ...tested.check(left)];
}

/** What a person must find in OpenCode after an install. */
export const LISTED = {
  command: ["ideate", "stridify"],
  agent: ["requirements-decomposer", "requirements-reviewer"],
  skill: ["stride-ideation"],
} as const;
