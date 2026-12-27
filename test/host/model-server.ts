// A model on 127.0.0.1 that speaks OpenAI's chat completions and follows a
// script, so a real OpenCode works a command with no account (W3396). A script
// is a generator: it yields what the model does next and gets back what
// OpenCode answered, so it can use real output and choose by it.
import type { Host } from "./setup";

export type Action =
  | { do: "shell"; command: string }
  | { do: "write"; path: string; content: string }
  | { do: "read"; path: string }
  | { do: "search"; text: string; path: string }
  | { do: "skill"; name: string }
  | { do: "agent"; name: string; prompt: string }
  /** `answer` is the option the user will choose. */
  | { do: "ask"; question: string; options: string[]; answer: string };

export type Script = Generator<Action, void, string>;

/** One conversation. `key` is a text that only this one's command holds; no key may be part of another. */
export interface Play {
  key: string;
  /** `received` is the command's text as OpenCode sent it to the model. */
  main(received: string): Script;
  /** What each agent does, by its name. */
  agents?: Record<string, AgentPlay>;
}

export interface AgentPlay {
  /** What it calls first, one after the other, also when OpenCode does not offer the tool: a steered model may. */
  tries?: Action[];
  answer: string;
  /** With this, the model provider refuses the agent's last request with this message, so the agent ends with an error. */
  refused?: string;
}

/** What has happened in a conversation so far. */
export interface Playing {
  received: string;
  /** `first` is what OpenCode 2 said when an agent started; its result then came in a later message. */
  steps: { action: Action; result: string; first?: string }[];
  /** What each started agent was sent and offered, and what each of its `tries` gave back. An agent started twice is here twice. */
  agents: { name: string; system: string; prompt: string; offered: string[]; results: string[] }[];
  /** The step whose result has not come yet. */
  pending?: Action;
  /** What went wrong; the conversation ends at the first one. */
  problems: string[];
  finished: boolean;
}

export interface ModelServer {
  /** What OpenCode's provider settings take as `baseURL`. */
  url: string;
  play(play: Play): Playing;
  /** Requests that belong to no conversation. */
  unknown: string[];
  stop(): Promise<void>;
}

/** A step as a call of the tool that this version of OpenCode has for it. */
export function toolCall(host: Host, action: Action): { tool: string; args: object } {
  const v1 = host === "V1";
  switch (action.do) {
    case "shell":
      return { tool: v1 ? "bash" : "shell", args: { command: action.command, ...(v1 && { description: "host test" }) } };
    case "write":
      return { tool: "write", args: { [v1 ? "filePath" : "path"]: action.path, content: action.content } };
    case "read":
      return { tool: "read", args: { [v1 ? "filePath" : "path"]: action.path } };
    case "search":
      return { tool: "grep", args: { pattern: action.text, path: action.path } };
    case "skill":
      return { tool: "skill", args: { [v1 ? "name" : "id"]: action.name } };
    case "agent": {
      const common = { description: "host test", prompt: action.prompt };
      return v1
        ? { tool: "task", args: { ...common, subagent_type: action.name } }
        : { tool: "subagent", args: { ...common, agent: action.name } };
    }
    case "ask": {
      const options = action.options.map((label) => ({ label, description: label }));
      return { tool: "question", args: { questions: [{ question: action.question, header: "Host test", options }] } };
    }
  }
}

/** Marks an agent's prompt, so that its requests are told from the main conversation's. */
export const agentMark = (name: string, key: string) => `[agent ${name} of ${key}]`;

interface Message {
  role?: string;
  content?: unknown;
}

const chunk = (delta: unknown, finish: string | null) => ({
  id: "host-test",
  object: "chat.completion.chunk",
  created: 1,
  model: "fake",
  choices: [{ index: 0, delta, finish_reason: finish }],
  usage: { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 },
});

function stream(delta: object, finish: string): Response {
  const events = [chunk({ role: "assistant", ...delta }, null), chunk({}, finish)];
  const body = events.map((event) => `data: ${JSON.stringify(event)}\n\n`).join("");
  return new Response(`${body}data: [DONE]\n\n`, { headers: { "content-type": "text/event-stream" } });
}

const call = ({ tool, args }: { tool: string; args: object }, id: number) => {
  const calls = [{ index: 0, id: `call_${id}`, type: "function", function: { name: tool, arguments: JSON.stringify(args) } }];
  return stream({ tool_calls: calls }, "tool_calls");
};

const say = (content: string) => stream({ content }, "stop");

/** A message's text: a string, or the text of its parts. */
function textOf(content: unknown): string {
  if (typeof content === "string") return content;
  if (!Array.isArray(content)) return JSON.stringify(content) ?? "";
  return content.map((part: { text?: unknown }) => (typeof part?.text === "string" ? part.text : "")).join("\n");
}

const textsOf = (messages: Message[], role: string) =>
  messages.filter((message) => message.role === role).map((message) => textOf(message.content)).join("\n");

/** What V2 answers at once when an agent starts; the agent's own answer comes later, in a turn of its own. */
const IN_BACKGROUND = /working in the background \(sessionID: (\w+)\)/i;
/** The later message that brings the result of the agent in this session. */
const resultOf = (session: string) => `<background-result kind="subagent" sessionID="${session}"`;

class Conversation {
  readonly state: Playing = { received: "", steps: [], agents: [], problems: [], finished: false };
  private script?: Script;
  /** How many steps have their result. */
  private answered = 0;

  constructor(
    private readonly host: Host,
    readonly play: Play,
  ) {}

  /** An agent's request: it gets the call of its next try, then the answer. One with no results yet is a new start. */
  agent(name: string, messages: Message[], offered: string[]): Response {
    const { tries = [], answer, refused } = this.play.agents![name];
    const results = messages.filter(({ role }) => role === "tool").map(({ content }) => textOf(content));
    const { agents } = this.state;
    if (results.length === 0) agents.push({ name, system: textsOf(messages, "system"), prompt: textsOf(messages, "user"), offered, results });
    else agents.findLast((known) => known.name === name)!.results = results;
    const next = tries[results.length];
    if (next) return call(toolCall(this.host, next), results.length);
    // 400: OpenCode asks again after a 5xx, and never ends the agent.
    return refused ? Response.json({ error: { message: refused, type: "invalid_request_error" } }, { status: 400 }) : say(answer);
  }

  main(messages: Message[], offered: string[]): Response {
    const { state } = this;
    if (state.finished) return say("finished");
    try {
      if (!this.script) {
        state.received = textsOf(messages, "user");
        this.script = this.play.main(state.received);
        this.advance();
      } else {
        const result = this.resultIn(messages);
        if (result === "wait") return say("waiting");
        if (result) this.advance(result);
      }
      if (!state.pending) {
        state.finished = true;
        return say("finished");
      }
      const { tool, args } = toolCall(this.host, state.pending);
      if (!offered.includes(tool)) throw new Error(`OpenCode offers no tool "${tool}"; it offers: ${offered.join(", ")}`);
      return call({ tool, args }, this.answered);
    } catch (error) {
      state.problems.push((error as Error).message);
      state.finished = true;
      return say("finished");
    }
  }

  /** The pending step's result; "wait" when it comes later; nothing when OpenCode only asks again. */
  private resultIn(messages: Message[]): { text: string; first?: string } | "wait" | undefined {
    const lastTool = messages.findLastIndex((message) => message.role === "tool");
    const results = messages.filter((message) => message.role === "tool").length;
    if (results === this.answered) return undefined;
    if (results !== this.answered + 1) throw new Error(`${results} results came for ${this.answered + 1} steps`);
    const text = textOf(messages[lastTool].content);
    const session = this.state.pending?.do === "agent" && IN_BACKGROUND.exec(text)?.[1];
    if (!session) return { text };
    const later = messages.slice(lastTool + 1).filter((message) => message.role !== "assistant").map((message) => textOf(message.content));
    const result = later.find((message) => message.includes(resultOf(session)));
    return result === undefined ? "wait" : { text: result, first: text };
  }

  private advance(result?: { text: string; first?: string }): void {
    const { state } = this;
    if (result && state.pending) {
      state.steps.push({ action: state.pending, result: result.text, ...(result.first && { first: result.first }) });
      this.answered++;
    }
    // Cleared first: a script that throws has no next step.
    state.pending = undefined;
    const next = result ? this.script!.next(result.text) : this.script!.next();
    if (!next.done) state.pending = next.value;
  }
}

export function startModelServer(host: Host): ModelServer {
  const conversations: Conversation[] = [];
  const unknown: string[] = [];

  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    async fetch(request) {
      const { pathname } = new URL(request.url);
      if (request.method !== "POST" || pathname !== "/v1/chat/completions") {
        unknown.push(`${request.method} ${pathname}`);
        return Response.json({ error: { message: "not found" } }, { status: 404 });
      }
      const asked = (await request.json()) as { messages?: Message[]; tools?: { function?: { name?: string } }[] };
      const messages = asked.messages ?? [];
      const offered = (asked.tools ?? []).map((tool) => tool.function?.name ?? "");
      // OpenCode also asks for a session title, with no tools: that is no turn.
      if (offered.length === 0) return say("Host test");

      const first = textOf(messages.find((message) => message.role === "user")?.content);
      const conversation = conversations.find(({ play }) => first.includes(play.key));
      if (!conversation) {
        unknown.push(`a model request of no case: ${first.slice(0, 200)}`);
        return say("finished");
      }
      const { play } = conversation;
      const agent = Object.keys(play.agents ?? {}).find((name) => first.includes(agentMark(name, play.key)));
      return agent ? conversation.agent(agent, messages, offered) : conversation.main(messages, offered);
    },
  });

  return {
    url: `http://127.0.0.1:${server.port}/v1`,
    play(play) {
      const conversation = new Conversation(host, play);
      conversations.push(conversation);
      return conversation.state;
    },
    unknown,
    stop: () => server.stop(true),
  };
}
