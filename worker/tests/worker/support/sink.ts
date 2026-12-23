export type Received = { method: string; path: string; query: string; authorization: string | null; body: string };

export type Sink = {
  url: string;
  received: Received[];
  keys: JsonWebKey[];
  answer: (path: string, status: number) => void;
  to: (path: string) => Received[];
  waitFor: (path: string, count: number) => Promise<Received[]>;
  stop: () => void;
};

export function startSink(): Sink {
  const received: Received[] = [];
  const keys: JsonWebKey[] = [];
  const statuses = new Map<string, number>();
  const server = Bun.serve({
    port: 0,
    hostname: "127.0.0.1",
    async fetch(request) {
      const url = new URL(request.url);
      if (url.pathname === "/cdn-cgi/access/certs") return Response.json({ keys });
      received.push({
        method: request.method,
        path: url.pathname,
        query: url.search,
        authorization: request.headers.get("authorization"),
        body: await request.text(),
      });
      return new Response("{}", { status: statuses.get(url.pathname) ?? 200 });
    },
  });
  const to = (path: string) => received.filter((entry) => entry.path === path);
  return {
    url: `http://127.0.0.1:${server.port}`,
    received,
    keys,
    answer: (path, status) => {
      statuses.set(path, status);
    },
    to,
    waitFor: async (path, count) => {
      const deadline = Date.now() + 10_000;
      while (to(path).length < count && Date.now() < deadline) await Bun.sleep(50);
      return to(path);
    },
    stop: () => server.stop(true),
  };
}
