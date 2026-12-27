// What a real OpenCode needs around it: a pinned release, an environment and a
// configuration of its own, and a proxy that notices calls to the outside
// (W3396). Follows stride-opencode/test/host/setup.ts; the pinned releases and
// their checksums are the same.
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { once } from "node:events";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmdirSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer, type AddressInfo, type Socket } from "node:net";
import { userInfo } from "node:os";
import { basename, delimiter, dirname, join } from "node:path";
import { pathToFileURL } from "node:url";
import { launch, type LaunchOptions } from "./processes";

export type Host = "V1" | "V2";

export interface Release {
  version: string;
  url: string;
  sha256: string;
}

/**
 * The OpenCode releases the test runs in, from the project's own GitHub
 * releases. The checksums are the `digest` GitHub publishes for each file:
 * gh api repos/anomalyco/opencode/releases/tags/v<version>
 */
export const RELEASES: Record<Host, { version: string; assets: Record<string, [file: string, sha256: string]> }> = {
  V1: {
    version: "1.19.6",
    assets: {
      "darwin-arm64": ["opencode-darwin-arm64.zip", "c0be3f34dde2fdcb31b25120f303c6ed5b69b828f16e5e0fbecff21a882adda1"],
      "darwin-x64": ["opencode-darwin-x64.zip", "39aabb10005059f80f007a119a33405dcd46325300993eb6cbcc961c7243dd31"],
      "linux-arm64": ["opencode-linux-arm64.tar.gz", "5b68c1f4c5e75b4134e664cc8f36d634d64208d4fcfe5bcf3b48bab699c2dbac"],
      "linux-x64": ["opencode-linux-x64.tar.gz", "47734e08968b30cc22a0bffb6d9feeed76ad4aa743213a12122040392d09a057"],
    },
  },
  V2: {
    version: "2.6.7",
    assets: {
      "darwin-arm64": ["opencode-darwin-arm64.zip", "d9e33dc8611784f98bfdf290a43fa3cd08c6c3da81e241bea583fe09c728ce51"],
      "darwin-x64": ["opencode-darwin-x64.zip", "b13e35a091aa5660a878ec47f572665c954259de610bdcbbe8377f2a6ee9350c"],
      "linux-arm64": ["opencode-linux-arm64.tar.gz", "0dfa90d9c80b232d017b6d14432306e47ed491eb9e99efdf2a8c2b4e261ee184"],
      "linux-x64": ["opencode-linux-x64.tar.gz", "528ca8f31e1260ac12e3a1898227637fec5254fd0286f0b56dbe740b8ba87217"],
    },
  },
};

export function pinnedRelease(host: Host, platform = `${process.platform}-${process.arch}`): Release {
  const { version, assets } = RELEASES[host];
  const asset = assets[platform];
  if (!asset) throw new Error(`no OpenCode ${version} is pinned for ${platform}; add it to RELEASES in test/host/setup.ts`);
  const [file, sha256] = asset;
  return { version, url: `https://github.com/anomalyco/opencode/releases/download/v${version}/${file}`, sha256 };
}

/** Names a folder with releases that are already on this machine: `<folder>/<version>/<file name>`. */
export const RELEASES_ENV = "OPENCODE_RELEASES_DIR";

/** Where `release` lies below the named folder. Both versions use the same file names, so each has its folder. */
export const pathIn = (folder: string, { version, url }: Release) => join(folder, version, basename(url));

/** The pinned release, taken from `folder` when it is there. Its checksum is checked either way. */
export function findRelease(host: Host, folder: string | undefined): Release {
  const pinned = pinnedRelease(host);
  const file = folder && pathIn(folder, pinned);
  return file && existsSync(file) ? { ...pinned, url: pathToFileURL(file).href } : pinned;
}

/** What OpenCode takes settings, plugins, skills and instructions from in a folder above a project. */
const SETTINGS = [".opencode", "opencode.json", "opencode.jsonc", ".agents", ".claude", "AGENTS.md", "CLAUDE.md"];

/**
 * Why a run in `dir` could not be kept apart from the user's own things. V2
 * looks for settings in every folder above a project, and no variable stops it.
 */
export function unfit(dir: string, env: Record<string, string | undefined> = process.env): string | undefined {
  for (let folder = dir; ; folder = dirname(folder)) {
    const found = SETTINGS.map((name) => join(folder, name)).find((file) => existsSync(file));
    if (found) return `OpenCode would read ${found}, which is above the temporary folder; set TMPDIR to a folder with nothing of the kind above it`;
    if (folder === dirname(folder)) break;
  }
  // Bun sends even a request to this machine through the proxy, and cannot be told not to once it runs.
  const direct = (env.no_proxy ?? env.NO_PROXY ?? "").split(",").map((host) => host.trim());
  if ((env.http_proxy ?? env.HTTP_PROXY) && !direct.some((host) => host === "127.0.0.1" || host === "*")) {
    return "the requests to OpenCode's server would go through your proxy; add 127.0.0.1 to NO_PROXY";
  }
  return undefined;
}

/** Where V2 opens its terminals' sockets, whatever its environment says. The user's own OpenCode 2 uses the same folder. */
export const SOCKETS = `/tmp/opencode-pty-${userInfo().uid}`;

/** Notes whether `folder` is there. Gives what removes it when it was not, unless something is in it by then. */
export function removeIfNew(folder: string): () => void {
  if (existsSync(folder)) return () => {};
  return () => {
    try {
      rmdirSync(folder);
    } catch {
      // It was never made, or another OpenCode uses it.
    }
  };
}

/** A port that is free now. V1 takes its usual 4096 when it is asked for any, and the user's own OpenCode may want that. */
export async function freePort(): Promise<number> {
  const server = createServer().listen(0, "127.0.0.1");
  await once(server, "listening");
  const { port } = server.address() as AddressInfo;
  await new Promise((closed) => server.close(closed));
  return port;
}

/** What a server and its projects write, below one temporary folder; `SOCKETS` is the one other place. */
export interface Folders {
  root: string;
  home: string;
  tmp: string;
  /** An empty folder for the server to start in; each case names its own project. */
  start: string;
  bin: string;
  /** The server's XDG_CONFIG_HOME. OpenCode, the installer and the commands each take the global folder from it. */
  config: string;
}

/** `config` is the usual ~/.config, unless a server is to have another. */
export function makeFolders(root: string, config = "h/.config"): Folders {
  const folders = { root, home: join(root, "h"), tmp: join(root, "t"), start: join(root, "s"), bin: join(root, "b"), config: join(root, config) };
  for (const folder of Object.values(folders)) mkdirSync(folder, { recursive: true });
  return folders;
}

const xdg = ({ home, config }: Folders) => ({
  XDG_CONFIG_HOME: config,
  // Not another name: the agents' rules refuse ~/.local/share/opencode/tool-output.
  XDG_DATA_HOME: join(home, ".local/share"),
  XDG_STATE_HOME: join(home, "s"),
  XDG_CACHE_HOME: join(home, "k"),
});

/** A program on this machine's PATH. */
export function find(program: string): string {
  // Bun looks in the PATH of its own start unless it is given one.
  const path = Bun.which(program, { PATH: process.env.PATH });
  if (!path) throw new Error(`${program} is not on the PATH; the host test needs it`);
  return path;
}

let python: string | undefined;
/** The python3 itself. The one on the PATH may be a link in the user's home, whose folder must stay off the test's PATH. */
function realPython(): string {
  if (python) return python;
  const show = "import os, sys; print(os.path.realpath(sys.executable))";
  const { stdout, status, stderr } = spawnSync(find("python3"), ["-I", "-c", show], { encoding: "utf8" });
  if (status !== 0) throw new Error(`python3 does not start: ${stderr}`);
  return (python = stdout.trim());
}

/** The whole environment of OpenCode. Built from nothing, so no setting or credential of the user is in it. */
export function childEnv(folders: Folders, proxyUrl: string, shell: string): Record<string, string> {
  const python3 = join(folders.bin, "python3");
  if (!existsSync(python3)) symlinkSync(realPython(), python3);
  // V1 downloads ripgrep from GitHub when it finds none, to list the files beside
  // a skill (packages/core/src/ripgrep/binary.ts at v1.19.6). This one finds nothing.
  writeFileSync(join(folders.bin, "rg"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
  const path = new Set([folders.bin, dirname(find("git")), dirname(find("curl")), "/usr/bin", "/bin", "/usr/sbin", "/sbin"]);
  const off = ["AUTOUPDATE", "MODELS_FETCH", "LSP_DOWNLOAD", "DEFAULT_PLUGINS", "FILEWATCHER", "CLAUDE_CODE"];
  const proxies = ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY"].flatMap((name) => [name, name.toLowerCase()]);
  const local = "127.0.0.1,localhost,::1";
  return {
    PATH: [...path].join(delimiter),
    HOME: folders.home,
    TMPDIR: folders.tmp,
    ...xdg(folders),
    SHELL: shell,
    TERM: "dumb",
    LC_ALL: "C",
    PYTHONDONTWRITEBYTECODE: "1",
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_CONFIG_NOSYSTEM: "1",
    ...Object.fromEntries(off.map((name) => [`OPENCODE_DISABLE_${name}`, "1"])),
    ...Object.fromEntries(proxies.map((name) => [name, proxyUrl])),
    NO_PROXY: local,
    no_proxy: local,
  };
}

/** OpenCode's configuration: the local model and nothing else. The plugin needs no entry in it. */
export function hostConfig(host: Host, modelUrl: string): Record<string, unknown> {
  // A context this large is never compacted, which would drop the command's text.
  const models = { fake: { name: "Fake", limit: { context: 1_000_000, output: 4000 } } };
  const settings = { baseURL: modelUrl, apiKey: "none" };
  const common = { $schema: "https://opencode.ai/config.json", share: "disabled", model: "fake/fake" };
  if (host === "V1") {
    return {
      ...common,
      autoupdate: false,
      small_model: "fake/fake",
      provider: { fake: { name: "Fake", npm: "@ai-sdk/openai-compatible", options: settings, models } },
    };
  }
  return {
    ...common,
    update: "disable",
    providers: { fake: { name: "Fake", package: "@opencode/ai/providers/openai-compatible", settings, models } },
  };
}

/**
 * Keeps V1 from installing the types of its plugin interface from npm into a
 * configuration folder: it does that in each one, with a plugin or without,
 * unless they look installed (packages/core/src/npm.ts at v1.19.6).
 */
export function pretendInstalled(dir: string): void {
  const dependencies = { "@opencode-ai/plugin": RELEASES.V1.version };
  mkdirSync(join(dir, "node_modules"), { recursive: true });
  writeFileSync(join(dir, "package.json"), JSON.stringify({ dependencies }));
  writeFileSync(join(dir, "package-lock.json"), JSON.stringify({ lockfileVersion: 3, packages: { "": { dependencies } } }));
}

/** Writes the configuration into the temporary home. */
export function writeConfig(host: Host, folders: Folders, config: Record<string, unknown>): void {
  const dir = join(xdg(folders).XDG_CONFIG_HOME, "opencode");
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "opencode.json"), JSON.stringify(config, null, 2));
  if (host === "V1") pretendInstalled(dir);
}

export interface OutsideRecorder {
  url: string;
  /** The hosts a program tried to reach through the proxy. */
  calls: string[];
  stop(): Promise<void>;
}

/**
 * A proxy that lets nothing through and notes who asked. A program that ignores
 * the proxy variables is not seen here; OpenCode's own settings above keep it
 * from calling out in the first place.
 */
export async function startOutsideRecorder(): Promise<OutsideRecorder> {
  const calls: string[] = [];
  const open = new Set<Socket>();
  const server = createServer((socket) => {
    open.add(socket);
    socket.on("close", () => open.delete(socket));
    socket.on("error", () => {});
    socket.once("data", (data) => {
      // "CONNECT host:443 HTTP/1.1" or "GET http://host/path HTTP/1.1"
      const [method, target = ""] = data.toString("latin1").split(/\s/, 2);
      calls.push(method === "CONNECT" ? target : (URL.parse(target)?.host ?? "(unreadable)"));
      socket.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
    });
  });
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  return {
    url: `http://127.0.0.1:${(server.address() as AddressInfo).port}`,
    calls,
    stop: () =>
      new Promise((resolve) => {
        server.close(() => resolve());
        for (const socket of open) socket.destroy();
      }),
  };
}

const allFiles = (dir: string) =>
  readdirSync(dir, { recursive: true, withFileTypes: true })
    .filter((entry) => entry.isFile())
    .map((entry) => join(entry.parentPath, entry.name));

/** Downloads a release into `dir`, an empty folder, and gives the path of its program. */
export async function fetchRelease(
  release: Release,
  dir: string,
  limitMs: number,
  options: Omit<LaunchOptions, "cwd" | "logFile" | "limitMs">,
): Promise<string> {
  const signal = AbortSignal.any([options.signal, AbortSignal.timeout(limitMs)]);
  let bytes: Uint8Array;
  try {
    const response = await fetch(release.url, { signal });
    if (!response.ok) throw new Error(`the server answered ${response.status}`);
    bytes = await response.bytes();
  } catch (error) {
    options.signal.throwIfAborted();
    throw new Error(`OpenCode ${release.version} could not be downloaded from ${release.url}: ${(error as Error).message}`);
  }
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  if (sha256 !== release.sha256) {
    throw new Error(`${release.url} has the checksum ${sha256}, not the pinned ${release.sha256}; it was not unpacked`);
  }

  const archive = join(dir, "archive");
  const files = join(dir, "files");
  const logFile = join(dir, "unpack.log");
  mkdirSync(files);
  writeFileSync(archive, bytes);
  // unzip for .zip, because GNU tar does not read it.
  const unpack = release.url.endsWith(".zip") ? ["unzip", "-q", archive, "-d", files] : ["tar", "-xf", archive, "-C", files];
  const { code } = await launch(unpack, { ...options, cwd: dir, logFile, limitMs });
  if (code !== 0) throw new Error(`${release.url} could not be unpacked: ${readFileSync(logFile, "utf8").trim()}`);
  const unpacked = allFiles(files);
  const program = unpacked.find((file) => file.endsWith("/opencode"));
  if (!program) {
    const names = unpacked.map((file) => file.slice(files.length + 1)).join(", ");
    throw new Error(`${release.url} holds no file named opencode; it holds: ${names || "nothing"}`);
  }
  return program;
}

/** What OpenCode printed and wrote to its own log files: nothing when it was never started. */
export function readLogs(folders: Folders, outputFile: string): string {
  const { XDG_DATA_HOME, XDG_STATE_HOME } = xdg(folders);
  const logs = [XDG_DATA_HOME, XDG_STATE_HOME]
    .filter((dir) => existsSync(dir))
    .flatMap(allFiles)
    .filter((file) => file.endsWith(".log"));
  return [outputFile, ...logs].filter((file) => existsSync(file)).map((file) => readFileSync(file, "utf8")).join("\n");
}
