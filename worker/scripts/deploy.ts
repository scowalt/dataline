const worker = "dataline";
const site = "https://dataline.scowalt.com";
const signIn = "https://scowalt.cloudflareaccess.com/";
const waitMs = 120_000;
const pauseMs = 5_000;
const requestMs = 10_000;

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

async function prove(tools: Tools, version: string): Promise<void> {
  const deadline = tools.now() + waitMs;
  for (;;) {
    let problem: Problem | null;
    try {
      problem = (await healthProblem(tools, version)) ?? (await overviewProblem(tools));
    } catch (error) {
      problem = { reason: `a request to ${site} failed: ${error instanceof Error ? error.message : String(error)}` };
    }
    if (!problem) return;
    if (problem.pageIsOpen || tools.now() >= deadline) throw new Error(problem.reason);
    await tools.sleep(pauseMs);
  }
}

async function rollBack(tools: Tools, { previous, uploaded, commit }: Release): Promise<void> {
  const live = await liveVersion(tools).catch(() => null);
  if (live !== null && live !== previous && live !== uploaded) {
    tools.log(`Not rolling back: another deploy has made ${live} live.`);
    return;
  }
  try {
    await tools.wrangler(["rollback", previous, "--name", worker, "--yes", "--message", `failed deploy of ${commit}`]);
    tools.log(`Rolled back to ${previous}.`);
  } catch (error) {
    tools.log(`ROLLBACK FAILED, ${uploaded} may still be live. Roll back to ${previous} by hand. ${String(error)}`);
  }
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
  const child = Bun.spawn(["bun", "x", "--no-install", "wrangler", ...args], { stdout: "pipe", stderr: "inherit" });
  const output = await new Response(child.stdout).text();
  process.stdout.write(output);
  const exitCode = await child.exited;
  if (exitCode !== 0) throw new Error(`wrangler ${args.join(" ")} exited with ${exitCode}`);
  return output;
}

if (import.meta.main) {
  const { CI_COMMIT_SHA: commit, CI_PIPELINE_NUMBER: pipeline } = process.env;
  if (!commit || !pipeline) throw new Error("CI_COMMIT_SHA and CI_PIPELINE_NUMBER must be set");
  await deploy(
    {
      wrangler,
      get: (url) => fetch(url, { redirect: "manual", signal: AbortSignal.timeout(requestMs) }),
      now: Date.now,
      sleep: Bun.sleep,
      log: console.log,
    },
    commit,
    `woodpecker-${pipeline}`,
  );
}
