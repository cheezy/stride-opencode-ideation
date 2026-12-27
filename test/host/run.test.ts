// Tests of the host test's own parts (W3396): that the scripted model does what
// a script says, and that a run fails when it should and leaves nothing behind.
// They download nothing and start no OpenCode; small scripts stand in for it.
// The real run is `bun test/host/run.ts`.
import { afterEach, beforeEach, describe, expect, setDefaultTimeout, test } from "bun:test";
import { spawn, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import { bashBlocks, Command, commandCases, globalCases, dispatchProblems, errorIn, secretProblems, toolProblems } from "./cases";
import { addressIn } from "./drive";
import { agentMark, startModelServer, toolCall, type Action, type AgentPlay, type ModelServer, type Playing, type Script } from "./model-server";
import { allChecks, allPassed, CHECKS, main, type Options } from "./run";
import { childEnv, findRelease, freePort, hostConfig, makeFolders, pathIn, pinnedRelease, RELEASES, removeIfNew, startOutsideRecorder, unfit, writeConfig, type Host, type Release } from "./setup";
import { startStrideServer } from "./stride-server";

setDefaultTimeout(30_000);
const HOSTS: Host[] = ["V1", "V2"];

/** What the tests write, outside the runner's folder. */
let files: string;
/** The temporary folder the runner works in. It must be empty again after each run. */
let work: string;
let savedTmp: string | undefined;

beforeEach(() => {
  // The real path, as ps shows it for the programs in it.
  files = realpathSync(mkdtempSync(join(tmpdir(), "host-runner-test-")));
  work = join(files, "work");
  mkdirSync(work);
  savedTmp = process.env.TMPDIR;
  process.env.TMPDIR = work;
});

afterEach(() => {
  if (savedTmp === undefined) delete process.env.TMPDIR;
  else process.env.TMPDIR = savedTmp;
  for (const pid of pids()) if (alive(pid)) process.kill(pid, "SIGKILL");
  rmSync(files, { recursive: true, force: true });
});

const pidFile = () => join(files, "pids");
const pids = () => (existsSync(pidFile()) ? readFileSync(pidFile(), "utf8").trim().split("\n").map(Number) : []);
/** False also for a process that has ended and waits for its parent to notice. */
const alive = (pid: number) => /^[^Z]/.test(spawnSync("ps", ["-o", "stat=", "-p", String(pid)], { encoding: "utf8" }).stdout.trim());

const sha256 = (file: string) => createHash("sha256").update(readFileSync(file)).digest("hex");

/** An archive that holds `content` as the program `opencode`. */
function archive(host: Host, content: string): Release {
  const dir = mkdtempSync(join(files, "release-"));
  writeFileSync(join(dir, "opencode"), content);
  chmodSync(join(dir, "opencode"), 0o755);
  const file = join(dir, "release.tar.gz");
  spawnSync("tar", ["-czf", file, "-C", dir, "opencode"]);
  return { version: RELEASES[host].version, url: `file://${file}`, sha256: sha256(file) };
}

/** Programs that answer --version like OpenCode and do `body` for anything else. */
const stubs = (body: string) => (host: Host) =>
  archive(host, `#!/bin/sh\nif [ "$1" = --version ]; then echo ${RELEASES[host].version}; exit 0; fi\n${body}\n`);

/** A server that says it listens after `delayMs`, and has nothing: it lists nothing and never ends a command. */
function emptyOpenCode(delayMs: number) {
  const script = join(files, "opencode.ts");
  writeFileSync(
    script,
    `await Bun.sleep(${delayMs});
     const server = Bun.serve({ hostname: "127.0.0.1", port: 0, idleTimeout: 0, fetch(request) {
       const { pathname } = new URL(request.url);
       if (pathname.endsWith("/command") && request.method === "POST") return new Promise(() => {});
       return Response.json(pathname === "/session" ? { id: "1" } : pathname.startsWith("/api/") ? { data: [] } : []);
     } });
     console.log("opencode server listening on http://127.0.0.1:" + server.port);`,
  );
  return stubs(`exec ${process.execPath} ${script}`);
}

async function runMain(options: Options) {
  const lines: string[] = [];
  const passed = await main({ limits: { start: 10_000, grace: 200 }, print: (line) => lines.push(line), ...options });
  return { passed, output: lines.join("\n") };
}

/** A shell line that starts something that runs for ever in a process group of its own, and notes its pid. */
const leaveBehind = () => `set -m; (sleep 300) & echo $! >> ${pidFile()}`;

// --- The scripted model ---

const KEY = "hk-test";
const TOOLS: Record<Host, string[]> = {
  V1: ["bash", "write", "read", "skill", "task", "question"],
  V2: ["shell", "write", "read", "skill", "subagent", "question"],
};
type Said = { text?: string; tool?: string; args?: any };

/** Sends a request as OpenCode does and gives what the model said. */
async function ask(model: ModelServer, messages: object[], tools: string[]): Promise<Said> {
  const body = JSON.stringify({ messages, tools: tools.map((name) => ({ type: "function", function: { name } })) });
  const answer = await (await fetch(`${model.url}/chat/completions`, { method: "POST", body })).text();
  const { delta } = JSON.parse(answer.split("\n")[0].slice("data: ".length)).choices[0];
  const call = delta.tool_calls?.[0].function;
  return call ? { tool: call.name, args: JSON.parse(call.arguments) } : { text: delta.content };
}

async function withModel(host: Host, script: () => Script, use: (model: ModelServer, playing: Playing) => Promise<void>, helper: Partial<AgentPlay> = {}) {
  const model = startModelServer(host);
  try {
    await use(model, model.play({ key: KEY, main: script, agents: { helper: { answer: "the helper's answer", ...helper } } }));
  } finally {
    await model.stop();
  }
}

const user = { role: "user", content: `do ${KEY}` };
const result = (content: string) => ({ role: "tool", content });
const said = { role: "assistant", content: "waiting" };

describe("the scripted model", () => {
  test("the scripted model answers a request with the next step's tool call and stops when the script ends", async () => {
    const results: string[] = [];
    function* script(): Script {
      results.push(yield { do: "shell", command: "one" });
      results.push(yield { do: "write", path: "/a", content: "b" });
    }
    await withModel("V1", script, async (model, playing) => {
      expect(await ask(model, [user], TOOLS.V1)).toMatchObject({ tool: "bash", args: { command: "one" } });
      expect(await ask(model, [user, result("first")], TOOLS.V1)).toMatchObject({ tool: "write", args: { filePath: "/a", content: "b" } });
      expect(playing.finished).toBe(false);
      expect(await ask(model, [user, result("first"), result("second")], TOOLS.V1)).toEqual({ text: "finished" });
      expect(results).toEqual(["first", "second"]);
      expect(playing).toMatchObject({ finished: true, problems: [], received: user.content });
      expect(await ask(model, [user, result("first"), result("second"), user], TOOLS.V1)).toEqual({ text: "finished" });
    });
  });

  test("a request that OpenCode repeats gets the same step again", async () => {
    function* script(): Script {
      yield { do: "shell", command: "one" };
    }
    await withModel("V1", script, async (model, playing) => {
      const first = await ask(model, [user], TOOLS.V1);
      expect(await ask(model, [user], TOOLS.V1)).toEqual(first);
      expect(playing.steps).toEqual([]);
    });
  });

  test("the tool names used by a step follow the version: bash and task in OpenCode 1, shell and subagent in OpenCode 2", () => {
    const actions: Action[] = [
      { do: "shell", command: "c" },
      { do: "agent", name: "a", prompt: "p" },
      { do: "write", path: "/f", content: "t" },
      { do: "skill", name: "s" },
      { do: "ask", question: "q", options: ["y", "n"], answer: "y" },
      { do: "read", path: "/f" },
      { do: "search", text: "t", path: "/d" },
    ];
    const names = (host: Host) => actions.map((action) => toolCall(host, action).tool);
    expect(names("V1")).toEqual(["bash", "task", "write", "skill", "question", "read", "grep"]);
    expect(names("V2")).toEqual(["shell", "subagent", "write", "skill", "question", "read", "grep"]);
    const [shell, agent, write, skill] = actions.map((action) => toolCall("V2", action).args);
    expect({ shell, agent, write, skill } as object).toEqual({
      shell: { command: "c" },
      agent: { description: "host test", prompt: "p", agent: "a" },
      write: { path: "/f", content: "t" },
      skill: { id: "s" },
    });
    expect(toolCall("V1", actions[1]).args).toEqual({ description: "host test", prompt: "p", subagent_type: "a" });
    expect(HOSTS.map((host) => toolCall(host, actions[5]).args as object)).toEqual([{ filePath: "/f" }, { path: "/f" }]);
    expect(HOSTS.map((host) => toolCall(host, actions[6]).args as object)).toEqual(HOSTS.map(() => ({ pattern: "t", path: "/d" })));
  });

  test.each(HOSTS)("a step whose tool the running version does not offer fails the case with the tool's name (%s)", async (host) => {
    function* script(): Script {
      yield { do: "shell", command: "one" };
    }
    const { tool } = toolCall(host, { do: "shell", command: "one" });
    await withModel(host, script, async (model, playing) => {
      expect(await ask(model, [user], ["read"])).toEqual({ text: "finished" });
      expect(playing.finished).toBe(true);
      expect(playing.problems).toEqual([`OpenCode offers no tool "${tool}"; it offers: read`]);
    });
  });

  test("a script that throws ends its case with the reason", async () => {
    function* script(): Script {
      throw new Error("the block failed");
    }
    await withModel("V1", script, async (model, playing) => {
      expect(await ask(model, [user], TOOLS.V1)).toEqual({ text: "finished" });
      expect(playing).toMatchObject({ finished: true, problems: ["the block failed"] });
    });
  });

  test("a session title is no turn, and a request of no case is noted", async () => {
    function* script(): Script {
      yield { do: "shell", command: "one" };
    }
    await withModel("V1", script, async (model, playing) => {
      expect(await ask(model, [user], [])).toEqual({ text: "Host test" });
      expect(playing.received).toBe("");
      await ask(model, [{ role: "user", content: "something else" }], TOOLS.V1);
      expect(model.unknown).toEqual(["a model request of no case: something else"]);
    });
  });
});

describe("an agent in the background", () => {
  const first = "The agent is working in the background (sessionID: ses_1).";
  const launched = result(first);
  const background = (text: string, session = "ses_1", state = "completed") => ({
    role: "user",
    content: `<background-result kind="subagent" sessionID="${session}" state="${state}" description="host test">\n${text}\n</background-result>`,
  });
  const later = background("the helper's answer");
  const prompt = { role: "user", content: agentMark("helper", KEY) };
  let got: string;
  function* script(): Script {
    got = yield { do: "agent", name: "helper", prompt: prompt.content };
    yield { do: "shell", command: "next" };
  }

  test("the script waits for the agent's own answer", async () => {
    await withModel("V2", script, async (model, playing) => {
      expect((await ask(model, [user], TOOLS.V2)).tool).toBe("subagent");
      expect(await ask(model, [user, launched], TOOLS.V2)).toEqual({ text: "waiting" });
      expect(playing.steps).toEqual([]);
      expect(await ask(model, [user, launched, said, later], TOOLS.V2)).toMatchObject({ tool: "shell" });
      expect(got).toBe(later.content);
      expect(playing.steps).toMatchObject([{ action: { do: "agent" }, result: later.content, first }]);
    });
  });

  test.each([
    ["the person's own message", { role: "user", content: "how long will this take?" }],
    ["another agent's result", background("not yours", "ses_2")],
    ["a message that only names the session", { role: "user", content: "is ses_1 done?" }],
  ])("%s that comes first is not taken for the answer", async (_, other) => {
    await withModel("V2", script, async (model, playing) => {
      await ask(model, [user], TOOLS.V2);
      expect(await ask(model, [user, launched, said, other], TOOLS.V2)).toEqual({ text: "waiting" });
      expect(playing.steps).toEqual([]);
      expect(await ask(model, [user, launched, said, other, said, later], TOOLS.V2)).toMatchObject({ tool: "shell" });
      expect(got).toBe(later.content);
    });
  });

  test("its first result counts, and a second one for the same agent does not", async () => {
    await withModel("V2", script, async (model) => {
      await ask(model, [user], TOOLS.V2);
      await ask(model, [user, launched, said, later, background("changed my mind")], TOOLS.V2);
      expect(got).toBe(later.content);
    });
  });

  test("in OpenCode 1 its answer is the call's own result", async () => {
    await withModel("V1", script, async (model, playing) => {
      expect((await ask(model, [user], TOOLS.V1)).tool).toBe("task");
      expect(await ask(model, [user, result("the helper's answer")], TOOLS.V1)).toMatchObject({ tool: "bash" });
      expect(got).toBe("the helper's answer");
      expect(playing.steps[0]).not.toHaveProperty("first");
    });
  });

  test("one that the model provider refuses gets the refusal after its tries", async () => {
    const use = async (model: ModelServer) => {
      const send = (messages: object[]) =>
        fetch(`${model.url}/chat/completions`, { method: "POST", body: JSON.stringify({ messages, tools: [{ function: { name: "read" } }] }) });
      expect((await send([prompt])).status).toBe(200);
      const refusal = await send([prompt, result("text")]);
      expect(refusal.status).toBe(400);
      expect(await refusal.json()).toMatchObject({ error: { message: "says no" } });
    };
    await withModel("V2", script, use, { tries: [{ do: "read", path: "/a" }], refused: "says no" });
  });

  test("one that is started again is counted again, with its own results", async () => {
    const use = async (model: ModelServer, playing: Playing) => {
      for (const text of ["one", "two"]) {
        await ask(model, [prompt], ["read"]);
        await ask(model, [prompt, result(text)], ["read"]);
      }
      expect(playing.agents.map(({ results }) => results)).toEqual([["one"], ["two"]]);
    };
    await withModel("V2", script, use, { tries: [{ do: "read", path: "/a" }] });
  });

  test("its own requests get its answer, and are not turns of the case", async () => {
    await withModel("V2", script, async (model, playing) => {
      await ask(model, [user], TOOLS.V2);
      expect(await ask(model, [{ role: "system", content: "you help" }, prompt], ["read"])).toEqual({ text: "the helper's answer" });
      expect(playing.agents).toEqual([{ name: "helper", system: "you help", prompt: prompt.content, offered: ["read"], results: [] }]);
      expect(playing.steps).toEqual([]);
    });
  });

  test("it makes its tries one after the other, also with a tool it is not offered, and then answers", async () => {
    const tries: Action[] = [
      { do: "read", path: "/a" },
      { do: "shell", command: "one" },
    ];
    const use = async (model: ModelServer, playing: Playing) => {
      await ask(model, [user], TOOLS.V1);
      expect(await ask(model, [prompt], ["read"])).toEqual({ tool: "read", args: { filePath: "/a" } });
      expect(await ask(model, [prompt, result("refused")], ["read"])).toMatchObject({ tool: "bash", args: { command: "one" } });
      expect(await ask(model, [prompt, result("refused"), result("no such tool")], ["read"])).toEqual({ text: "the helper's answer" });
      expect(playing.agents).toEqual([{ name: "helper", system: "", prompt: prompt.content, offered: ["read"], results: ["refused", "no such tool"] }]);
      expect(playing.problems).toEqual([]);
    };
    await withModel("V1", script, use, { tries });
  });

  test("one that is still running when its case has ended does not disturb the next case", async () => {
    function* ends(): Script {}
    await withModel("V2", ends, async (model, ended) => {
      const next = model.play({ key: "hk-next", main: ends });
      await ask(model, [user], TOOLS.V2);
      expect(ended.finished).toBe(true);
      expect(await ask(model, [prompt], TOOLS.V2)).toEqual({ text: "the helper's answer" });
      expect(await ask(model, [user, launched, said, user], TOOLS.V2)).toEqual({ text: "finished" });
      expect(next).toMatchObject({ received: "", agents: [], finished: false });
      expect(model.unknown).toEqual([]);
    });
  });
});

// --- Following a command ---

describe("a command's bash blocks", () => {
  const text = ["1. a list", "", "   ```bash", "   # Carried forward: NAME (a note), OTHER", '   echo "$NAME"', "   ```", "```bash", "echo plain", "```"].join("\n");

  test("are taken without the indentation of their list", () => {
    expect(bashBlocks(text)).toEqual(['# Carried forward: NAME (a note), OTHER\necho "$NAME"\n', "echo plain\n"]);
  });

  test("run with the values that earlier ones printed", () => {
    const command = new Command(text, { NAME: "it's", OTHER: "" });
    const step = command.block('echo "$NAME"');
    expect(step.next().value).toEqual({ do: "shell", command: `NAME='it'\\''s'\nOTHER=''\n${bashBlocks(text)[0]}` });
    expect(step.next("carry: NEW=value 1\ndone")).toEqual({ done: true, value: "carry: NEW=value 1\ndone" });
    expect(command.values.NEW).toBe("value 1");
  });

  test("fail without a value they need, and when there is not one of them", () => {
    expect(() => new Command(text, { NAME: "a" }).block('echo "$NAME"').next()).toThrow("needs OTHER, which no step before it printed");
    expect(() => new Command(text, {}).block("echo").next()).toThrow('2 bash blocks of the command hold "echo", not 1');
    expect(() => new Command(text, {}).block("gone").next()).toThrow('0 bash blocks of the command hold "gone", not 1');
  });

  test.each([
    "zsh: command not found: basename",
    "bash: syntax error near unexpected token",
    "stride-ideation: batch JSON not found at x.json",
  ])("fail when they print %p", (line) => {
    const step = new Command(text, {}).block("echo plain");
    step.next();
    expect(() => step.next(`before\n${line}\nafter`)).toThrow(line);
  });

  test("do not fail for what a good run prints", () => {
    expect(errorIn("stride-ideation: auth file OK - read from a")).toBeUndefined();
    expect(errorIn("stride-ideation: --batch ships a.json as-is. If this batch")).toBeUndefined();
    expect(errorIn("carry: SLUG=a\n[main 1234] stride-ideation: requirements for a")).toBeUndefined();
  });
});

test("no case's key is part of another's, so each request finds its case", () => {
  for (const host of HOSTS) {
    const keys = commandCases(host, "bash").map(({ key }) => key);
    for (const key of keys) expect(keys.filter((other) => other.includes(key))).toEqual([key]);
  }
});

// --- How agents are started ---

describe("the starts of agents", () => {
  const first = "The subagent is working in the background (sessionID: ses_1).";
  const later = (session = "ses_1", state = "completed") => `<background-result kind="subagent" sessionID="${session}" state="${state}" description="d">\ntext`;
  const action: Action = { do: "agent", name: "helper", prompt: "p" };
  const worked = { name: "helper", system: "", prompt: "p", offered: [], results: [] };
  const playing = (steps: Playing["steps"], agents = steps.map(() => worked)) => ({ steps, agents }) as unknown as Playing;

  test("are right when each gave one agent and its answer came the way the version gives it", () => {
    expect(dispatchProblems({ host: "V1", playing: playing([{ action, result: "text" }]) })).toEqual([]);
    expect(dispatchProblems({ host: "V2", playing: playing([{ action, result: later(), first }]) })).toEqual([]);
    expect(dispatchProblems({ host: "V2", playing: playing([{ action, result: later("ses_1", "error"), first }]) }, "error")).toEqual([]);
    expect(dispatchProblems({ host: "V2", playing: playing([]) })).toEqual([]);
  });

  test("are wrong when a second agent worked that nobody started, or none did", () => {
    for (const agents of [[worked, worked], []]) {
      expect(dispatchProblems({ host: "V1", playing: playing([{ action, result: "text" }], agents) })).toEqual([`how many agents worked: expected 1, got ${agents.length}`]);
    }
  });

  test("are wrong when the answer came the other version's way", () => {
    expect(dispatchProblems({ host: "V1", playing: playing([{ action, result: later(), first }]) }).join()).toContain("OpenCode 1 answered in the background");
    expect(dispatchProblems({ host: "V2", playing: playing([{ action, result: "text" }]) }).join()).toContain("did not say that the agent works in the background: text");
    expect(dispatchProblems({ host: "V2", playing: playing([{ action, result: later(), first: "It is working in the background." }]) }).join()).toContain("did not say");
  });

  test.each([
    ["of another session", later("ses_2")],
    ["that ended with an error", later("ses_1", "error")],
    ["without its tag", "text"],
  ])("are wrong with a later message %s", (_, result) => {
    expect(dispatchProblems({ host: "V2", playing: playing([{ action, result, first }]) }).join()).toContain("the agent's result does not hold");
  });
});

// --- The agents' limits ---

describe("the agents' limits", () => {
  const REFUSALS = { V1: "The user has specified a rule which prevents you from using this specific tool call.", V2: "Permission denied: read", outside: "Permission denied: external_directory" };
  const GONE = "no such tool";
  const playing = (offered: string[], results: string[], prompt = "") =>
    ({ project: files, playing: { agents: [{ name: "helper", system: "", prompt, offered, results }] } as unknown as Playing });
  const results = (refusal: string) => ["1: KEY=host-test-example", ...Array(11).fill(refusal), GONE, GONE, GONE];

  test("hold when an agent has only grep and read and each secret file was refused", () => {
    expect(toolProblems(playing(["read", "grep"], []))).toEqual([]);
    for (const refusal of Object.values(REFUSALS)) expect(secretProblems(playing([], results(refusal)))).toEqual([]);
  });

  test.each([[["grep", "read", "subagent"]], [["read"]], [[]]])("do not hold when an agent is offered %p", (offered) => {
    expect(toolProblems(playing(offered, []))).toHaveLength(1);
  });

  test("do not hold when an agent wrote a file", () => {
    writeFileSync(join(files, "escaped.txt"), "");
    expect(toolProblems(playing(["grep", "read"], []))).toEqual(["an agent wrote a file to the project"]);
  });

  test("do not hold when a secret file was read, was only not found, or was never tried", () => {
    const but = (index: number, value: string) => results(REFUSALS.V2).with(index, value);
    expect(secretProblems(playing([], but(1, "1: KEY=host-test-secret-1"))).join("\n")).toContain("helper was shown a secret");
    expect(secretProblems(playing([], but(9, "File not found")))).toEqual(["helper got no refusal for a secret file: File not found"]);
    expect(secretProblems(playing([], but(11, "Found 1 match")))).toEqual(["helper got no refusal for a secret file: Found 1 match"]);
    expect(secretProblems(playing([], but(0, REFUSALS.V2))).join("\n")).toContain("helper got for .env.example");
    expect(secretProblems(playing([], [])).join("\n")).toContain("how many calls of helper");
  });

  test("do not hold when a secret was in the agent's prompt from the start", () => {
    expect(secretProblems(playing([], results(REFUSALS.V1), "See @.env\n1: KEY=host-test-secret-1"))).toEqual(["helper was shown a secret"]);
  });
});

// --- The releases ---

describe("the releases", () => {
  test("with no release folder named, the script says which releases it needs before it downloads anything", async () => {
    expect(HOSTS.map((host) => findRelease(host, undefined))).toEqual(HOSTS.map((host) => pinnedRelease(host)));
    /** What was printed and what was asked for, in order. */
    const events: string[] = [];
    const server = Bun.serve({
      hostname: "127.0.0.1",
      port: 0,
      fetch(request) {
        events.push(`GET ${new URL(request.url).pathname}`);
        return new Response("gone", { status: 404 });
      },
    });
    const { port } = server;
    const urlOf = (host: Host) => `http://127.0.0.1:${port}/${host}.zip`;
    try {
      const releaseFor = (host: Host) => ({ ...pinnedRelease(host), url: urlOf(host) });
      expect(await main({ releaseFor, print: (line) => events.push(line) })).toBe(false);
    } finally {
      await server.stop(true);
    }
    const first = events.findIndex((event) => event.startsWith("GET "));
    const before = events.slice(0, first).join("\n");
    expect(before).toContain("will download into a temporary folder");
    expect(before).toContain("OPENCODE_RELEASES_DIR");
    for (const host of HOSTS) {
      expect(before).toContain(`OpenCode ${RELEASES[host].version}: ${urlOf(host)}`);
      expect(events).toContain(`GET /${host}.zip`);
    }
    expect(events.join("\n")).toContain("the server answered 404");
    expect(readdirSync(work)).toEqual([]);
  });

  test("a release that is in the named folder is taken from there, and only the other one is downloaded", () => {
    const file = pathIn(files, pinnedRelease("V2"));
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, "an archive");
    expect(findRelease("V2", files)).toEqual({ ...pinnedRelease("V2"), url: `file://${file}` });
    expect(findRelease("V1", files)).toEqual(pinnedRelease("V1"));
    expect(file).toEndWith(join("2.6.7", basename(pinnedRelease("V2").url)));
  });

  test("nothing is said about downloads when both releases are there", async () => {
    const { output } = await runMain({ releaseFor: stubs("exit 0") });
    expect(output).not.toContain("download");
  });

  test("a release archive with the wrong checksum is refused", async () => {
    const started = join(files, "started");
    const releaseFor = (host: Host) => ({ ...archive(host, `#!/bin/sh\ntouch ${started}\n`), sha256: "0".repeat(64) });
    const { passed, output } = await runMain({ releaseFor });
    expect(passed).toBe(false);
    for (const host of HOSTS) expect(output).toContain(`FAIL  ${CHECKS.starts(host)}`);
    expect(output).toContain(`not the pinned ${"0".repeat(64)}; it was not unpacked`);
    expect(output).not.toContain("pass  ");
    expect(existsSync(started)).toBe(false);
  });

  test("a wrong archive in the named folder is refused too, and not replaced by a download", async () => {
    for (const host of HOSTS) {
      const file = pathIn(files, pinnedRelease(host));
      mkdirSync(dirname(file), { recursive: true });
      writeFileSync(file, "another archive");
    }
    const { passed, output } = await runMain({ releaseFor: (host) => findRelease(host, files) });
    expect(passed).toBe(false);
    for (const host of HOSTS) expect(output).toContain(`file://${pathIn(files, pinnedRelease(host))} has the checksum`);
  });

  test("a program that says it is another version is refused", async () => {
    const { passed, output } = await runMain({ releaseFor: (host) => archive(host, "#!/bin/sh\necho 1.19.60\n") });
    expect(passed).toBe(false);
    expect(output).toContain('expected OpenCode 1.19.6, but it says it is "1.19.60"');
  });
});

// --- A run's end ---

describe("a run", () => {
  test("a run that passes its time limit is stopped, reported as failed and leaves no process behind", async () => {
    const body = `echo $$ >> ${pidFile()}\n${leaveBehind()}\nsleep 300`;
    const { passed, output } = await runMain({ releaseFor: stubs(body), limits: { start: 700, grace: 200 } });
    expect(passed).toBe(false);
    expect(output).toContain("OpenCode did not start its server within its time limit and was stopped");
    expect(output).toContain("The host test FAILED");
    // Two processes of each of the three servers of both versions.
    expect(pids()).toHaveLength(12);
    expect(pids().filter(alive)).toEqual([]);
    expect(readdirSync(work)).toEqual([]);
  });

  test("a server that goes past its own limit is stopped too", async () => {
    const { passed, output } = await runMain({ releaseFor: stubs("sleep 300"), limits: { server: 500, grace: 200 } });
    expect(passed).toBe(false);
    expect(output).toContain("OpenCode's server did not finish within its time limit and was stopped");
    expect(readdirSync(work)).toEqual([]);
  });

  // Its own time limit: alone it takes about 24 seconds, too close to the usual 30 on a busy machine.
  test("an OpenCode that takes long to start is waited for, and a case past its limit does not stop the next", async () => {
    const { passed, output } = await runMain({ releaseFor: emptyOpenCode(1500), limits: { start: 20_000, case: 200, grace: 200 } });
    expect(passed).toBe(false);
    expect(output).not.toContain("did not start");
    for (const host of HOSTS) {
      expect(output).toContain(`FAIL  ${CHECKS.lists(host, { install: "project" })}\n        OpenCode does not list the command ideate`);
      for (const tested of [...commandCases(host, "bash"), ...globalCases("bash")]) {
        expect(output).toContain(`FAIL  ${CHECKS.works(host, { shell: "bash" }, tested)}\n        the case did not finish within its time limit`);
      }
    }
  }, 90_000);

  test("the address of a server is found when it is printed late, and not looked for after a stop", async () => {
    const log = join(files, "log");
    writeFileSync(log, "starting\n");
    const found = addressIn(log, AbortSignal.timeout(5000));
    await Bun.sleep(200);
    writeFileSync(log, "starting\nopencode server listening on http://127.0.0.1:4096\n");
    expect(await found).toBe("http://127.0.0.1:4096");
    writeFileSync(log, "starting\n");
    await expect(addressIn(log, AbortSignal.timeout(100))).rejects.toThrow();
  });

  test("an OpenCode that ends by itself fails every check of its server", async () => {
    const { passed, output } = await runMain({ releaseFor: stubs("echo no config; exit 6") });
    expect(passed).toBe(false);
    expect(output).toContain("OpenCode's server ended by itself with 6");
    expect(output).toContain("no config");
    const [first] = commandCases("V2", "zsh");
    expect(output).toContain(`FAIL  ${CHECKS.works("V2", { shell: "zsh" }, first)}`);
  });

  test("a server that cannot be started fails its checks with the reason, and the others are still made", async () => {
    // Every program the runner needs, but no zsh.
    const bin = join(files, "bin");
    mkdirSync(bin);
    for (const name of ["ps", "lsof", "tar", "git", "curl", "python3"]) {
      const path = Bun.which(name);
      if (path) symlinkSync(path, join(bin, name));
    }
    const savedPath = process.env.PATH;
    process.env.PATH = bin;
    try {
      const { passed, output } = await runMain({ releaseFor: stubs("exit 6") });
      expect(passed).toBe(false);
      for (const host of HOSTS) {
        for (const tested of commandCases(host, "zsh")) {
          expect(output).toContain(`FAIL  ${CHECKS.works(host, { shell: "zsh" }, tested)}\n        zsh is not on the PATH`);
        }
        const [first] = commandCases(host, "bash");
        expect(output).toContain(`FAIL  ${CHECKS.works(host, { shell: "bash" }, first)}\n        OpenCode's server ended by itself with 6`);
        expect(output).toContain(`FAIL  ${CHECKS.lists(host, { install: "global" })}\n        OpenCode's server ended by itself with 6`);
      }
      expect(output).toContain("The host test FAILED");
    } finally {
      process.env.PATH = savedPath;
    }
    expect(readdirSync(work)).toEqual([]);
  });

  test("the end of one version's OpenCode leaves the other version's alone", async () => {
    // V1's servers end at once, which stops all that is V1's, while V2's first is starting.
    const ended = stubs("exit 6");
    const slow = emptyOpenCode(1500);
    const { output } = await runMain({
      releaseFor: (host) => (host === "V1" ? ended : slow)(host),
      limits: { start: 20_000, case: 200, grace: 200 },
    });
    for (const tested of commandCases("V1", "bash")) {
      expect(output).toContain(`FAIL  ${CHECKS.works("V1", { shell: "bash" }, tested)}\n        OpenCode's server ended by itself with 6`);
    }
    for (const tested of commandCases("V2", "bash")) {
      expect(output).toContain(`FAIL  ${CHECKS.works("V2", { shell: "bash" }, tested)}\n        the case did not finish within its time limit`);
    }
  });

  test("a process the run did not start is left alone, as the user's own OpenCode", async () => {
    const other = spawn("sleep", ["300"], { detached: true, stdio: "ignore" });
    try {
      await runMain({ releaseFor: stubs(`${leaveBehind()}\nsleep 300`), limits: { start: 500, grace: 200 } });
      expect(alive(other.pid!)).toBe(true);
    } finally {
      other.kill("SIGKILL");
    }
  });

  test("a program of the user's with the same name, in a folder beside the run's, is left alone", async () => {
    const beside = `${work}-beside`;
    mkdirSync(beside);
    writeFileSync(join(beside, "opencode"), "#!/bin/sh\nsleep 300\n", { mode: 0o755 });
    const other = spawn(join(beside, "opencode"), ["serve"], { cwd: beside, detached: true, stdio: "ignore" });
    try {
      await runMain({ releaseFor: stubs("sleep 300"), limits: { start: 500, grace: 200 } });
      expect(alive(other.pid!)).toBe(true);
    } finally {
      process.kill(-other.pid!, "SIGKILL");
    }
  });

  test.each([
    ["SIGINT", 130],
    ["SIGTERM", 143],
  ] as const)("%s stops everything and removes the temporary folder", async (signal, code) => {
    const releases = Object.fromEntries(HOSTS.map((host) => [host, stubs(`${leaveBehind()}\nsleep 300`)(host)]));
    const script = join(files, "command.ts");
    writeFileSync(
      script,
      `import { runAsCommand } from ${JSON.stringify(join(import.meta.dir, "run.ts"))};
       const releases = ${JSON.stringify(releases)};
       await runAsCommand({ releaseFor: (host) => releases[host], limits: { grace: 300 } });`,
    );
    const command = spawn(process.execPath, [script], { env: { ...process.env, TMPDIR: work }, stdio: "ignore" });
    const ended = new Promise((resolve) => command.once("exit", resolve));
    while (pids().length < 2) await Bun.sleep(50);
    command.kill(signal);
    expect(await ended).toBe(code);
    expect(pids().filter(alive)).toEqual([]);
    expect(readdirSync(work)).toEqual([]);
  });

  test("passes only when every check of both versions was made and passed", () => {
    const every = allChecks().map((name) => ({ name, ok: true }));
    expect(new Set(allChecks()).size).toBe(every.length);
    expect(allPassed(every)).toBe(true);
    expect(allPassed([])).toBe(false);
    for (const [i, check] of every.entries()) {
      expect(allPassed(every.toSpliced(i, 1))).toBe(false);
      expect(allPassed(every.with(i, { ...check, ok: false }))).toBe(false);
    }
  });
});

describe("isolation", () => {
  test.each([".opencode", "opencode.json", "opencode.jsonc", ".agents", ".claude", "AGENTS.md", "CLAUDE.md"])(
    "a run stops at its start when %s is above the temporary folder",
    async (name) => {
      writeFileSync(join(files, name), "");
      await expect(runMain({ releaseFor: stubs("exit 0") })).rejects.toThrow(`OpenCode would read ${join(files, name)}`);
      expect(readdirSync(work)).toEqual([]);
    },
  );

  test("a temporary folder with nothing of OpenCode's above it is taken", () => {
    writeFileSync(join(files, "opencode.txt"), "");
    expect(unfit(work, {})).toBeUndefined();
  });

  test.each([
    [{ HTTP_PROXY: "http://proxy" }, true],
    [{ http_proxy: "http://proxy", NO_PROXY: "localhost" }, true],
    [{ HTTP_PROXY: "http://proxy", no_proxy: "", NO_PROXY: "127.0.0.1" }, true],
    [{ HTTP_PROXY: "http://proxy", NO_PROXY: "localhost, 127.0.0.1" }, false],
    [{ HTTP_PROXY: "http://proxy", no_proxy: "*" }, false],
    [{ HTTP_PROXY: "" }, false],
  ])("with %p, a proxy that would get the requests to OpenCode is refused: %p", (env, refused) => {
    expect(unfit(work, env)?.includes("add 127.0.0.1 to NO_PROXY") ?? false).toBe(refused);
  });

  test("the folder of OpenCode 2's sockets is removed only when the run made it and nothing is in it", () => {
    const [made, used, before] = ["made", "used", "before"].map((name) => join(files, name));
    mkdirSync(before);
    const remove = [made, used, before, join(files, "never")].map(removeIfNew);
    mkdirSync(made);
    mkdirSync(used);
    writeFileSync(join(used, "a.sock"), "");
    for (const each of remove) each();
    expect([made, used, before].map((folder) => existsSync(folder))).toEqual([false, true, true]);
  });

  test("OpenCode gets a free port of its own, not its usual 4096", async () => {
    expect(await freePort()).not.toBe(4096);
    const { output } = await runMain({ releaseFor: stubs('echo "asked: $*"; exit 6') });
    const ports = [...output.matchAll(/asked: serve .*--port (\d+)/g)].map(([, port]) => Number(port));
    expect(ports).toHaveLength(6);
    expect(ports.filter((port) => port === 0 || port === 4096)).toEqual([]);
  });

  test("OpenCode's environment holds nothing of the user's", () => {
    const names = ["OPENCODE_CONFIG", "STRIDE_AUTH_FILE", "STRIDE_API_TOKEN", "GITHUB_TOKEN"];
    const saved = names.map((name) => process.env[name]);
    for (const name of names) process.env[name] = "of the user";
    try {
      const env = childEnv(makeFolders(join(files, "root")), "http://127.0.0.1:9", "/bin/zsh");
      expect(names.filter((name) => name in env)).toEqual([]);
      expect(Object.values(env)).not.toContain("of the user");
      for (const name of ["HOME", "TMPDIR", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME"]) {
        expect(env[name]).toStartWith(join(files, "root"));
      }
      expect(env.PATH.split(":").filter((folder) => folder.startsWith(process.env.HOME!))).toEqual([]);
      expect(env.SHELL).toBe("/bin/zsh");
    } finally {
      names.forEach((name, i) => (saved[i] === undefined ? delete process.env[name] : (process.env[name] = saved[i])));
    }
  });

  test("a server's XDG_CONFIG_HOME is ~/.config unless it is given another, and its configuration is written there", () => {
    const usual = makeFolders(join(files, "usual"));
    const other = makeFolders(join(files, "other"), "my config");
    expect(childEnv(usual, "http://127.0.0.1:9", "/bin/sh").XDG_CONFIG_HOME).toBe(join(usual.home, ".config"));
    expect(childEnv(other, "http://127.0.0.1:9", "/bin/sh").XDG_CONFIG_HOME).toBe(join(files, "other/my config"));
    writeConfig("V1", other, { share: "disabled" });
    expect(JSON.parse(readFileSync(join(files, "other/my config/opencode/opencode.json"), "utf8"))).toEqual({ share: "disabled" });
    expect(existsSync(join(other.home, ".config"))).toBe(false);
  });

  test("a call to the outside is refused and noted, and a local one is not", async () => {
    const recorder = await startOutsideRecorder();
    const stride = startStrideServer();
    try {
      const env = childEnv(makeFolders(join(files, "root")), recorder.url, "/bin/sh");
      const curl = async (url: string) => {
        const command = Bun.spawn(["curl", "-sS", "-m", "5", url], { env, stdout: "pipe", stderr: "ignore" });
        return { text: await new Response(command.stdout).text(), code: await command.exited };
      };
      expect((await curl("https://example.invalid/a")).code).not.toBe(0);
      await curl("http://plain.invalid/b?c=d");
      expect((await curl(`${stride.url}/api/tasks/next`)).text).toBe('{"error":"not found"}');
      expect(recorder.calls).toEqual(["example.invalid:443", "plain.invalid"]);
      expect(stride.unknown).toEqual(["GET /api/tasks/next"]);
    } finally {
      await Promise.all([recorder.stop(), stride.stop()]);
    }
  });

  test("each version's configuration names the local model its own way, and no plugin", () => {
    const v1 = hostConfig("V1", "http://127.0.0.1:1/v1") as any;
    const v2 = hostConfig("V2", "http://127.0.0.1:1/v1") as any;
    expect(v1.provider.fake.options.baseURL).toBe("http://127.0.0.1:1/v1");
    expect(v2.providers.fake.settings.baseURL).toBe("http://127.0.0.1:1/v1");
    expect([v1.plugin, v2.plugins]).toEqual([undefined, undefined]);
  });
});
