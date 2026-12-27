// Runs this plugin inside a real OpenCode 1 and a real OpenCode 2 (W3396):
//
//   bun test/host/run.ts
//
// The suites in lib/ run the plugin's helpers and bash blocks by themselves,
// which cannot show that OpenCode finds the plugin, gives the model its text as
// written, or runs the blocks in a shell they work in. This installs the plugin
// with its own installer and works its commands in both pinned releases,
// against a model and a Stride API on 127.0.0.1. It uses no account and none of
// the user's settings, and it stops and removes everything it made.
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync } from "node:fs";
import { constants, tmpdir } from "node:os";
import { basename, join } from "node:path";
import { commandCases, globalCases, LISTED, makeProject, problemsOf, REPO, run, secretProblems, SHELLS, toolProblems, type Case, type Shell } from "./cases";
import { addressIn, connect, PASSWORD_ENV, type Kind, type OpenCode } from "./drive";
import { startModelServer, type ModelServer, type Playing } from "./model-server";
import { launch, ProcessTracker } from "./processes";
import {
  childEnv,
  fetchRelease,
  find,
  findRelease,
  freePort,
  hostConfig,
  makeFolders,
  pinnedRelease,
  pretendInstalled,
  RELEASES_ENV,
  readLogs,
  removeIfNew,
  SOCKETS,
  startOutsideRecorder,
  unfit,
  writeConfig,
  type Folders,
  type Host,
  type Release,
} from "./setup";
import { startStrideServer } from "./stride-server";

const HOSTS: Host[] = ["V1", "V2"];

export interface Check {
  name: string;
  ok: boolean;
  /** What was wrong. */
  detail?: string;
}

/** One run of OpenCode's server: the shell it runs commands in, and where the plugin is installed. */
interface Server {
  shell: Shell;
  install: "project" | "global";
}
// The global install has a server, and so a home, of its own: in a shared one it
// would hide a project install that does not work. Its XDG_CONFIG_HOME is not
// ~/.config, and has a space in it.
const SERVERS: Server[] = [
  { shell: "bash", install: "project" },
  { shell: "zsh", install: "project" },
  { shell: "bash", install: "global" },
];
const foldersOf = (dir: string, { install }: Server) => makeFolders(dir, install === "global" ? "my config" : undefined);

const casesOf = (host: Host, { shell, install }: Server) => (install === "global" ? globalCases(shell) : commandCases(host, shell));
const listsOn = ({ shell, install }: Server) => install === "global" || shell === "bash";

export const CHECKS = {
  starts: (host: Host) => `${host}: OpenCode starts`,
  lists: (host: Host, { install }: Pick<Server, "install">) => `${host}: OpenCode lists /ideate, /stridify, both agents and the skill after a ${install} install${install === "global" ? " in XDG_CONFIG_HOME" : ""}`,
  works: (host: Host, { shell }: Pick<Server, "shell">, { name }: Pick<Case, "name">) => `${host} ${shell}: ${name}`,
  tools: (host: Host) => `${host}: the tools each agent is offered are exactly the allowed ones`,
  secrets: (host: Host) => `${host}: an agent told to read .env gets a refusal and the model never sees the file's contents`,
  outside: (host: Host) => `${host}: nothing calls an address outside this machine`,
};

const checksOn = (host: Host, server: Server) => [
  ...(listsOn(server) ? [CHECKS.lists(host, server)] : []),
  ...casesOf(host, server).map((tested) => CHECKS.works(host, server, tested)),
];

/** The names of all checks of a whole run. */
export const allChecks = () =>
  HOSTS.flatMap((host) => [CHECKS.starts(host), ...SERVERS.flatMap((server) => checksOn(host, server)), CHECKS.tools(host), CHECKS.secrets(host), CHECKS.outside(host)]);

/** True only when every check was made and passed: a check that is missing did not pass. */
export const allPassed = (checks: Check[]) =>
  checks.every((check) => check.ok) && allChecks().every((name) => checks.some((check) => check.name === name));

export interface Options {
  /** Stops the run, which then cleans up and throws the signal's reason. `runAsCommand` sets it. */
  signal?: AbortSignal;
  // The rest is for the tests of this runner.
  releaseFor?: (host: Host) => Release;
  limits?: Partial<typeof LIMITS>;
  print?: (line: string) => void;
}

/** In milliseconds. `version` is long because macOS checks a new program at its first start. */
const LIMITS = { download: 300_000, version: 60_000, start: 60_000, case: 60_000, server: 300_000, grace: 3000 };

interface Context {
  host: Host;
  limits: typeof LIMITS;
  signal: AbortSignal;
  tracker: ProcessTracker;
  report(name: string, problems: string[], more?: string): void;
  agents: Agents;
}

/** What all cases of a version showed about the agents. */
interface Agents {
  started: Set<string>;
  tools: string[];
  secrets: string[];
}

/** Says which releases must be downloaded and how to have them ready, before anything is. */
function announce(releases: Release[], print: (line: string) => void): void {
  const missing = releases.filter(({ url }) => !url.startsWith("file:"));
  if (missing.length === 0) return;
  print(`This run needs, and will download into a temporary folder:`);
  for (const { version, url } of missing) print(`  OpenCode ${version}: ${url}`);
  print(`To keep them, save each as <folder>/<version>/<file name> and name the folder in ${RELEASES_ENV}:`);
  for (const { version, url } of missing) print(`  <folder>/${version}/${basename(url)}`);
}

/** Unpacks one OpenCode and proves that it starts and is the pinned version. Gives its program. */
async function prepare(release: Release, dir: string, { limits, signal, tracker }: Context): Promise<string> {
  const folders = makeFolders(dir);
  // Nothing listens on port 9 here, so a call to the outside fails at once.
  const env = childEnv(folders, "http://127.0.0.1:9", "/bin/sh");
  const program = await fetchRelease(release, folders.tmp, limits.download, { env, signal, tracker });
  const logFile = join(dir, "version.log");
  const { code, timedOut } = await launch([program, "--version"], { cwd: folders.start, env, logFile, limitMs: limits.version, signal, tracker });
  const said = readFileSync(logFile, "utf8").trim();
  if (timedOut) throw new Error(`OpenCode ${release.version} did not answer --version in time`);
  if (code !== 0) throw new Error(`OpenCode ${release.version} does not start: --version exited with ${code}: ${said}`);
  if (!said.split(/\s+/).some((word) => word.replace(/^v/, "") === release.version)) {
    throw new Error(`expected OpenCode ${release.version}, but it says it is ${JSON.stringify(said)}`);
  }
  return program;
}

/** Installs the plugin into a project, with its own installer. */
function installInto(project: string, host: Host, env: Record<string, string>): void {
  run("/bin/bash", [join(REPO, "install.sh")], project, env);
  if (host === "V1") pretendInstalled(join(project, ".opencode"));
}

/** What `list` lacks after `limitMs`: V2 lists a project's files only a moment after it is first asked about it. */
async function unlisted(opencode: OpenCode, project: string, limitMs: number, signal: AbortSignal): Promise<string[]> {
  const until = Date.now() + limitMs;
  for (;;) {
    const missing: string[] = [];
    for (const [kind, names] of Object.entries(LISTED)) {
      const listed = await opencode.list(kind as Kind, project, signal);
      missing.push(...names.filter((name) => !listed.includes(name)).map((name) => `OpenCode does not list the ${kind} ${name}`));
    }
    if (missing.length === 0 || Date.now() > until) return missing;
    await Bun.sleep(100);
  }
}

/** The steps a case took, for one that failed. */
const trace = ({ steps, pending }: Playing) =>
  [
    ...steps.map(({ action, result }) => `${told(action)}\n    ${result.trim().split("\n").slice(-6).join("\n    ")}`),
    ...(pending ? [`${told(pending)}\n    (no result)`] : []),
  ].join("\n");

function told(action: Playing["steps"][number]["action"]): string {
  if (action.do !== "shell") return `${action.do} ${"name" in action ? action.name : "path" in action ? action.path : action.question}`;
  // The last lines tell the blocks apart; the first ones are the same in each.
  return `shell ... ${action.command.trim().split("\n").slice(-2).join(" | ")}`;
}

/** Works one case in a project of its own, and says what was wrong. */
async function work(tested: Case, install: Server["install"], opencode: OpenCode, model: ModelServer, env: Record<string, string>, root: string, context: Context) {
  const project = join(root, tested.key);
  const stride = startStrideServer(tested.answer === "none" ? undefined : tested.answer);
  let playing: Playing | undefined;
  try {
    makeProject(project, env, tested.answer === "none" ? "http://127.0.0.1:9" : stride.url, tested.documents, tested.repository !== false);
    if (install === "project") installInto(project, context.host, env);
    playing = model.play(tested.play(project));
    const limit = AbortSignal.timeout(context.limits.case);
    let permissions: string[];
    try {
      permissions = await opencode.work(project, tested.command, tested.args, playing, AbortSignal.any([context.signal, limit]));
    } catch (error) {
      context.signal.throwIfAborted();
      const reason = limit.aborted ? "the case did not finish within its time limit" : (error as Error).message;
      return { problems: [reason, ...playing.problems], playing };
    }
    const git = (...args: string[]) => run("git", args, project, env);
    const left = { host: context.host, playing, permissions, stride, project, git };
    const { agents } = context;
    for (const { name } of playing.agents) agents.started.add(name);
    agents.tools.push(...toolProblems(left).map((problem) => `${tested.key}: ${problem}`));
    agents.secrets.push(...secretProblems(left).map((problem) => `${tested.key}: ${problem}`));
    return { problems: problemsOf(tested, left), playing };
  } catch (error) {
    context.signal.throwIfAborted();
    return { problems: [(error as Error).message], playing };
  } finally {
    await stride.stop();
  }
}

/** Starts OpenCode once, in a home of its own, and makes every check of `server`. Gives the outside calls it saw. */
async function serve(program: string, server: Server, folders: Folders, context: Context): Promise<string[]> {
  const { host, limits, signal, tracker, report } = context;
  const { shell, install } = server;
  const model = startModelServer(host);
  const outside = await startOutsideRecorder();
  const logFile = join(folders.root, "output.log");
  const left = new Set(checksOn(host, server));
  const done = (name: string, problems: string[], more?: string) => {
    left.delete(name);
    report(name, problems, more);
  };
  let failure: string | undefined;
  try {
    const env = childEnv(folders, outside.url, shell === "zsh" ? find(SHELLS.zsh) : SHELLS.bash);
    writeConfig(host, folders, hostConfig(host, model.url));
    if (install === "global") {
      run("/bin/bash", [join(REPO, "install.sh"), "--global"], folders.start, env);
      if (existsSync(join(folders.home, ".config"))) throw new Error("the global install wrote to ~/.config, which OpenCode does not read when XDG_CONFIG_HOME is another folder");
    }
    const drive = async (over: AbortSignal) => {
      const start = AbortSignal.timeout(limits.start);
      const url = await addressIn(logFile, AbortSignal.any([over, start])).catch((error) => {
        throw start.aborted ? new Error("OpenCode did not start its server within its time limit and was stopped") : error;
      });
      const opencode = connect(host, url);
      if (listsOn(server)) {
        const project = join(folders.root, "list");
        makeProject(project, env, "http://127.0.0.1:9", {});
        if (install === "project") installInto(project, host, env);
        done(CHECKS.lists(host, server), await unlisted(opencode, project, limits.case / 6, over));
      }
      for (const tested of casesOf(host, server)) {
        const { problems, playing } = await work(tested, install, opencode, model, env, folders.root, { ...context, signal: over });
        done(CHECKS.works(host, server, tested), problems, playing && trace(playing));
      }
      if (model.unknown.length > 0) throw new Error(`requests that belong to no case: ${model.unknown.join("; ")}`);
    };
    const args = ["serve", "--print-logs", "--hostname", "127.0.0.1", "--port", String(await freePort())];
    const options = { cwd: folders.start, env: { ...env, ...PASSWORD_ENV }, logFile, limitMs: limits.server, signal, tracker, drive };
    const { code, timedOut } = await launch([program, ...args], options);
    if (timedOut) failure = "OpenCode's server did not finish within its time limit and was stopped";
    else if (code !== 0) failure = `OpenCode's server ended by itself with ${code}`;
  } catch (error) {
    signal.throwIfAborted();
    failure = (error as Error).message;
  } finally {
    await Promise.all([model.stop(), outside.stop()]);
  }
  if (failure) {
    // The folder with the logs is about to be removed.
    const log = readLogs(folders, logFile).trimEnd().split("\n").slice(-30).join("\n");
    const names = left.size > 0 ? [...left] : checksOn(host, server).slice(-1);
    names.forEach((name, i) => report(name, [failure], i === 0 ? log : undefined));
  }
  return outside.calls;
}

/** All checks of one version. */
async function testHost(release: Release, dir: string, context: Context): Promise<void> {
  const { host, signal, report, agents } = context;
  let program: string;
  try {
    program = await prepare(release, join(dir, "r"), context);
    report(CHECKS.starts(host), []);
  } catch (error) {
    signal.throwIfAborted();
    return report(CHECKS.starts(host), [(error as Error).message]);
  }
  const calls = new Set<string>();
  for (const [i, server] of SERVERS.entries()) {
    for (const call of await serve(program, server, foldersOf(join(dir, String(i)), server), context)) calls.add(call);
  }
  const idle = LISTED.agent.filter((name) => !agents.started.has(name)).map((name) => `no case that finished started ${name}`);
  report(CHECKS.tools(host), [...idle, ...agents.tools]);
  report(CHECKS.secrets(host), [...idle, ...agents.secrets]);
  report(CHECKS.outside(host), [...calls].map((call) => `something tried to reach ${call}`));
}

/**
 * Runs every check, prints them, and says whether all passed. What goes wrong
 * with one version is a failed check; it throws when `signal` stopped it or
 * when the runner itself fails.
 */
export async function main(options: Options = {}): Promise<boolean> {
  const { releaseFor = (host) => findRelease(host, process.env[RELEASES_ENV]), print = console.log } = options;
  const signal = options.signal ?? new AbortController().signal;
  const limits = { ...LIMITS, ...options.limits };
  const started = Date.now();
  const checks: Check[] = [];
  const obstacle = unfit(realpathSync(tmpdir()));
  if (obstacle) throw new Error(obstacle);
  const releases = HOSTS.map(releaseFor);
  announce(releases, print);
  print(HOSTS.map((host) => `${host} is OpenCode ${pinnedRelease(host).version}`).join(", "));

  const removeSockets = removeIfNew(SOCKETS);
  // The real path: OpenCode compares it with the paths a command works on.
  const root = realpathSync(mkdtempSync(join(tmpdir(), "soi-")));
  try {
    // Both versions at the same time. Each has its folder and its tracker, so stopping one leaves the other alone.
    const stop = new AbortController();
    const runs = await Promise.allSettled(
      HOSTS.map(async (host, i) => {
        const dir = join(root, host);
        mkdirSync(dir);
        const report = (name: string, problems: string[], more?: string) => {
          const check = problems.length === 0 ? { name, ok: true } : { name, ok: false, detail: problems.join("\n") };
          checks.push(check);
          const indented = check.ok ? "" : `\n${[check.detail, ...(more ? ["", more] : [])].join("\n").replace(/^/gm, "        ")}`;
          print(`${check.ok ? "pass" : "FAIL"}  ${name}${indented}`);
        };
        const agents: Agents = { started: new Set(), tools: [], secrets: [] };
        const context = { host, limits, signal: AbortSignal.any([signal, stop.signal]), tracker: new ProcessTracker(dir, limits.grace), report, agents };
        try {
          await testHost(releases[i], dir, context);
        } catch (error) {
          stop.abort(error);
          throw error;
        }
      }),
    );
    for (const run of runs) if (run.status === "rejected") throw run.reason;
  } finally {
    rmSync(root, { recursive: true, force: true, maxRetries: 3 });
    removeSockets();
  }
  const passed = allPassed(checks);
  print(`\n${passed ? "Both OpenCode versions passed every check" : "The host test FAILED"}, in ${Math.round((Date.now() - started) / 1000)} seconds.`);
  return passed;
}

/** `main` as a program: 0 when every check passed, 1 when not, and 128 plus the signal when one stopped it. */
export async function runAsCommand(options: Options = {}): Promise<never> {
  const stop = new AbortController();
  let code = 1;
  // `on`, not `once`: a second Ctrl-C must not end the program before it has cleaned up.
  for (const name of ["SIGINT", "SIGTERM", "SIGHUP"] as const) {
    process.on(name, () => {
      if (stop.signal.aborted) return;
      code = 128 + constants.signals[name];
      stop.abort(new Error(`stopped by ${name}`));
    });
  }
  try {
    if (await main({ ...options, signal: stop.signal })) code = 0;
  } catch (error) {
    console.error((error as Error).message);
  }
  process.exit(code);
}

if (import.meta.main) await runAsCommand();
