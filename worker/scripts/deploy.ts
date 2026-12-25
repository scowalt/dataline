const worker = "dataline";
const site = "https://dataline.scowalt.com";
const signIn = "https://scowalt.cloudflareaccess.com/";
const waitMs = 120_000;
const pauseMs = 5_000;
const requestMs = 10_000;
const commandMs = 180_000;
const passesNeeded = 5;

export type Tools = {
  wrangler: (args: string[]) => Promise<string>;
  get: (url: string) => Promise<Response>;
  now: () => number;
  sleep: (ms: number) => Promise<unknown>;
  log: (line: string) => void;
};

type Problem = { reason: string; pageIsOpen?: boolean };
type Release = { previous: string; uploaded: string; commit: string };

async function liveVersion(tools: Tools): Promise<string> {
  const status = JSON.parse(await tools.wrangler(["deployments", "status", "--name", worker, "--json"])) as {
    versions: { version_id: string; percentage: number }[];
  };
  const live = status.versions.find((version) => version.percentage === 100);
  if (!live) throw new Error(`no version of ${worker} serves all traffic, so there is nothing to roll back to`);
  return live.version_id;
}

async function upload(tools: Tools, tag: string, commit: string): Promise<string> {
  const output = await tools.wrangler(["versions", "upload", "--tag", tag, "--message", commit]);
  const version = /Worker Version ID:\s*([0-9a-f-]{36})/.exec(output)?.[1];
  if (!version) throw new Error("wrangler versions upload did not report a version ID");
  return version;
}

async function healthProblem(tools: Tools, version: string): Promise<Problem | null> {
  const response = await tools.get(`${site}/health`);
  if (response.status !== 200) return { reason: `/health returned ${response.status}` };
  const body = (await response.json().catch(() => null)) as { ok?: unknown; version?: unknown } | null;
  if (body?.ok !== true) return { reason: "/health did not report ok" };
  if (body.version !== version) return { reason: `/health reports version ${String(body.version ?? "none")}, not ${version}` };
  return null;
}

async function overviewProblem(tools: Tools): Promise<Problem | null> {
  const response = await tools.get(`${site}/`);
  if (response.status === 401 || response.status === 403) return null;
  if (response.status === 302 && response.headers.get("location")?.startsWith(signIn)) return null;
  return { reason: `a signed-out visit to the overview page returned ${response.status}`, pageIsOpen: response.ok };
}

async function check(tools: Tools, version: string): Promise<Problem | null> {
  try {
    return (await healthProblem(tools, version)) ?? (await overviewProblem(tools));
  } catch (error) {
    return { reason: `a request to ${site} failed: ${error instanceof Error ? error.message : String(error)}` };
  }
}

async function prove(tools: Tools, version: string): Promise<void> {
  const deadline = tools.now() + waitMs;
  let passes = 0;
  let lastReason = "the checks were too slow";
  for (;;) {
    const problem = await check(tools, version);
    if (problem?.pageIsOpen) throw new Error(problem.reason);
    if (problem) {
      passes = 0;
      lastReason = problem.reason;
    } else if (++passes === passesNeeded) return;
    if (tools.now() >= deadline) {
      throw new Error(`no ${passesNeeded} checks in a row passed within two minutes. Last failure: ${lastReason}`);
    }
    await tools.sleep(pauseMs);
  }
}

async function rollBack(tools: Tools, { previous, uploaded, commit }: Release): Promise<void> {
  let failure = "";
  for (let calls = 0; ; calls++) {
    if (calls === 1) await tools.sleep(pauseMs);
    const live = await liveVersion(tools).catch(() => null);
    if (live !== null && live !== previous && live !== uploaded) {
      tools.log(`Not rolling back: another deploy has made ${live} live.`);
      return;
    }
    if (calls > 0 && live === previous) break;
    if (calls === 2) {
      tools.log(`ROLLBACK FAILED, ${uploaded} may still be live. Roll back to ${previous} by hand. ${failure}`);
      return;
    }
    try {
      await tools.wrangler(["rollback", previous, "--name", worker, "--yes", "--message", `failed deploy of ${commit}`]);
      break;
    } catch (error) {
      failure = String(error);
      tools.log(failure);
    }
  }
  tools.log(`Rolled back to ${previous}.`);
}

export async function deploy(tools: Tools, commit: string, tag: string): Promise<void> {
  const previous = await liveVersion(tools);
  tools.log(`Live version before this deploy: ${previous}`);
  await tools.wrangler(["d1", "migrations", "apply", worker, "--remote"]);
  const uploaded = await upload(tools, tag, commit);
  try {
    await tools.wrangler(["versions", "deploy", `${uploaded}@100%`, "--yes", "--message", commit]);
    await prove(tools, uploaded);
  } catch (error) {
    tools.log(`Deploy of ${uploaded} failed. ${error instanceof Error ? error.message : String(error)}`);
    await rollBack(tools, { previous, uploaded, commit });
    throw error;
  }
  tools.log(`Deployed ${uploaded}: /health reports it and the overview page refuses a signed-out visitor.`);
}

async function wrangler(args: string[]): Promise<string> {
  const child = Bun.spawn(["bun", "x", "--no-install", "wrangler", ...args], {
    stdout: "pipe",
    stderr: "inherit",
    timeout: commandMs,
  });
  const output = await new Response(child.stdout).text();
  process.stdout.write(output);
  const exitCode = await child.exited;
  if (exitCode !== 0) throw new Error(`wrangler ${args.join(" ")} exited with ${exitCode}`);
  return output;
}

export function get(url: string): Promise<Response> {
  return fetch(url, { redirect: "manual", keepalive: false, signal: AbortSignal.timeout(requestMs) });
}

if (import.meta.main) {
  const { CI_COMMIT_SHA: commit, CI_PIPELINE_NUMBER: pipeline } = process.env;
  if (!commit || !pipeline) throw new Error("CI_COMMIT_SHA and CI_PIPELINE_NUMBER must be set");
  await deploy(
    {
      wrangler,
      get,
      now: Date.now,
      sleep: Bun.sleep,
      log: console.log,
    },
    commit,
    `woodpecker-${pipeline}`,
  );
}
