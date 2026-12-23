import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const workerRoot = join(import.meta.dir, "..", "..", "..");
const wrangler = join(workerRoot, "node_modules", "wrangler", "bin", "wrangler.js");
const startupDeadlineMs = 90_000;
const environment = { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "true" };

export type RunningWorker = {
  url: string;
  sql: (statement: string) => Promise<void>;
  rows: (statement: string) => Promise<Record<string, unknown>[]>;
  cron: (expression: string) => Promise<void>;
  stop: () => Promise<void>;
};

async function wranglerOnce(args: string[]): Promise<string> {
  const child = Bun.spawn(["node", wrangler, ...args], { cwd: workerRoot, env: environment, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
  const [out, err, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
  if (code !== 0) throw new Error(`wrangler ${args.join(" ")} exited ${code}\n${out}${err}`);
  return out;
}

export function freePort(): number {
  const listener = Bun.listen({ hostname: "127.0.0.1", port: 0, socket: { data() {} } });
  const { port } = listener;
  listener.stop(true);
  return port;
}

async function drain(stream: ReadableStream<Uint8Array>, into: string[]): Promise<void> {
  const decoder = new TextDecoder();
  for await (const chunk of stream) into.push(decoder.decode(chunk, { stream: true }));
}

export async function startWorker(vars: Record<string, string>, port = freePort()): Promise<RunningWorker> {
  const persistTo = mkdtempSync(join(tmpdir(), "dataline-worker-"));
  const local = ["--local", "--persist-to", persistTo];
  await wranglerOnce(["d1", "migrations", "apply", "dataline", ...local]);
  const sql = async (statement: string) => {
    await wranglerOnce(["d1", "execute", "dataline", ...local, "--command", statement]);
  };
  const rows = async (statement: string) => {
    const [result] = JSON.parse(await wranglerOnce(["d1", "execute", "dataline", ...local, "--json", "--command", statement])) as {
      results: Record<string, unknown>[];
    }[];
    return result?.results ?? [];
  };

  const url = `http://127.0.0.1:${port}`;
  const child = Bun.spawn(
    [
      "node",
      wrangler,
      "dev",
      "--ip",
      "127.0.0.1",
      "--port",
      String(port),
      "--local-upstream",
      `127.0.0.1:${port}`,
      "--inspector-port",
      String(freePort()),
      "--persist-to",
      persistTo,
      "--show-interactive-dev-session=false",
      "--test-scheduled",
      ...Object.entries({ PUBLIC_ORIGIN: url, ...vars }).flatMap(([name, value]) => ["--var", `${name}:${value}`]),
    ],
    { cwd: workerRoot, env: environment, stdin: "ignore", stdout: "pipe", stderr: "pipe" },
  );

  const output: string[] = [];
  const drained = Promise.all([drain(child.stdout, output), drain(child.stderr, output)]);
  const stop = async () => {
    child.kill();
    await child.exited;
    await drained;
    rmSync(persistTo, { recursive: true, force: true });
  };
  const cron = async (expression: string) => {
    const response = await fetch(`${url}/__scheduled?cron=${encodeURIComponent(expression)}`);
    if (!response.ok) throw new Error(`cron ${expression} answered ${response.status}: ${await response.text()}`);
  };

  const deadline = Date.now() + startupDeadlineMs;
  while (Date.now() < deadline && child.exitCode === null) {
    try {
      if ((await fetch(`${url}/health`)).ok) return { url, sql, rows, cron, stop };
    } catch {}
    await Bun.sleep(250);
  }

  const exitCode = child.exitCode;
  await stop();
  throw new Error(`wrangler dev did not answer /health (exit code ${exitCode})\n${output.join("")}`);
}
