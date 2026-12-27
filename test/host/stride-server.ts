// A stand-in for the Stride API on 127.0.0.1 (W3396). It answers the one
// request /stridify sends, as a case wants it answered, and records it.

/** The made-up token in the test projects' credentials file. */
export const TOKEN = "stride_host_test_made_up";

export interface Post {
  authorization: string | null;
  contentType: string | null;
  body: string;
}

export interface Answer {
  status: number;
  body: string;
}

export interface StrideServer {
  url: string;
  posts: Post[];
  /** Requests this server has no answer for: "GET /api/tasks/1". */
  unknown: string[];
  stop(): Promise<void>;
}

interface Goal {
  title: string;
  tasks: { title: string }[];
}

/** What Stride answers when it created the goals. */
function created(body: string): Response {
  const { goals } = JSON.parse(body) as { goals: Goal[] };
  const numbered = goals.map(({ title, tasks }, i) => ({
    goal: { identifier: `G${9001 + i}`, title },
    child_tasks: tasks.map((task, k) => ({ identifier: `W${9001 + 100 * i + k}`, title: task.title })),
  }));
  return Response.json({ success: true, total: goals.length, goals: numbered }, { status: 201 });
}

export function startStrideServer(answer?: Answer): StrideServer {
  const posts: Post[] = [];
  const unknown: string[] = [];
  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    async fetch(request) {
      const call = `${request.method} ${new URL(request.url).pathname}`;
      if (call !== "POST /api/tasks/batch") {
        unknown.push(call);
        return Response.json({ error: "not found" }, { status: 404 });
      }
      const body = await request.text();
      const { headers } = request;
      posts.push({ authorization: headers.get("authorization"), contentType: headers.get("content-type"), body });
      return answer ? new Response(answer.body, { status: answer.status }) : created(body);
    },
  });
  return { url: `http://127.0.0.1:${server.port}`, posts, unknown, stop: () => server.stop(true) };
}
