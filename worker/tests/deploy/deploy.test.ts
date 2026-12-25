import { describe, expect, test } from "bun:test";
import { deploy, get, type Tools } from "../../scripts/deploy.ts";

const previous = "11111111-1111-4111-8111-111111111111";
const uploaded = "22222222-2222-4222-8222-222222222222";
const other = "33333333-3333-4333-8333-333333333333";

const healthy = () => Response.json({ ok: true, version: uploaded });
const signInRedirect = () =>
  new Response(null, { status: 302, headers: { location: "https://scowalt.cloudflareaccess.com/cdn-cgi/access/login/x" } });

type World = {
  traffic?: { version_id: string; percentage: number }[];
  health?: (elapsedMs: number) => Response;
  overview?: () => Response;
  failing?: string;
  afterDeploy?: string;
  rollbacks?: ("refused" | "worked without saying so" | "refused, then another deploy")[];
};

async function run(world: World = {}) {
  let traffic = world.traffic ?? [{ version_id: previous, percentage: 100 }];
  let clock = 0;
  const commands: string[] = [];
  const logs: string[] = [];
  const serve = (version: string) => (traffic = [{ version_id: version, percentage: 100 }]);

  const tools: Tools = {
    wrangler: async (args) => {
      const command = args[0] === "rollback" ? "rollback" : args.slice(0, 2).join(" ");
      commands.push(command);
      if (command === "versions deploy") serve(world.afterDeploy ?? uploaded);
      if (command === world.failing) throw new Error(`wrangler ${command} exited with 1`);
      if (command === "rollback") {
        const trouble = world.rollbacks?.shift();
        if (trouble === "refused, then another deploy") serve(other);
        if (!trouble || trouble === "worked without saying so") serve(args[1]!);
        if (trouble) throw new Error("wrangler rollback exited with 1");
      }
      if (command === "deployments status") return JSON.stringify({ versions: traffic });
      if (command === "versions upload") return `Uploaded dataline\nWorker Version ID: ${uploaded}\n`;
      return "";
    },
    get: async (url) => (url.endsWith("/health") ? (world.health ?? healthy)(clock) : (world.overview ?? signInRedirect)()),
    now: () => clock,
    sleep: async (ms) => (clock += ms),
    log: (line) => logs.push(line),
  };

  const error = await deploy(tools, "abc123", "woodpecker-7").then(
    () => null,
    (thrown: Error) => thrown.message,
  );
  return { error, commands, logs: logs.join("\n"), live: traffic[0]?.version_id, waited: clock };
}

const toDeploy = ["deployments status", "d1 migrations", "versions upload", "versions deploy"];
const toRollBack = [...toDeploy, "deployments status", "rollback"];

describe("a proven deploy", () => {
  test("keeps the new version", async () => {
    const result = await run();
    expect(result).toMatchObject({ error: null, commands: toDeploy, live: uploaded, waited: 20_000 });
  });

  test("waits for the new version to reach /health", async () => {
    const result = await run({
      health: (elapsed) => (elapsed < 30_000 ? Response.json({ ok: true, version: previous }) : healthy()),
    });
    expect(result).toMatchObject({ error: null, live: uploaded, waited: 50_000 });
  });

  test("needs five passes in a row while old and new versions are both answering", async () => {
    const result = await run({
      health: (elapsed) => (elapsed === 20_000 ? Response.json({ ok: true, version: previous }) : healthy()),
    });
    expect(result).toMatchObject({ error: null, live: uploaded, waited: 45_000 });
  });

  test.each([401, 403])("accepts a %i for the signed-out overview page", async (status) => {
    const result = await run({ overview: () => new Response("", { status }) });
    expect(result).toMatchObject({ error: null, live: uploaded });
  });
});

describe("a deploy that fails its proof rolls back", () => {
  test.each([
    ["another version", () => Response.json({ ok: true, version: previous }), `reports version ${previous}`],
    ["no version", () => Response.json({ ok: true }), "reports version none"],
    ["not ok", () => Response.json({ ok: false, version: uploaded }), "did not report ok"],
    ["an error", () => new Response("boom", { status: 500 }), "/health returned 500"],
  ])("when /health reports %s for two minutes", async (_, health, reason) => {
    const result = await run({ health });
    expect(result.error).toContain(reason);
    expect(result).toMatchObject({ commands: toRollBack, live: previous, waited: 120_000 });
  });

  test("when the old version still answers one check in four after two minutes", async () => {
    const result = await run({
      health: (elapsed) => (elapsed % 20_000 === 15_000 ? Response.json({ ok: true, version: previous }) : healthy()),
    });
    expect(result.error).toContain("no 5 checks in a row passed within two minutes");
    expect(result).toMatchObject({ commands: toRollBack, live: previous, waited: 120_000 });
  });

  test("at once when the overview page is open to a signed-out visitor", async () => {
    const result = await run({ overview: () => new Response("<h1>calls</h1>") });
    expect(result.error).toContain("signed-out visit to the overview page returned 200");
    expect(result).toMatchObject({ commands: toRollBack, live: previous, waited: 0 });
  });

  test("when the overview page redirects somewhere other than the sign-in", async () => {
    const result = await run({ overview: () => new Response(null, { status: 302, headers: { location: "/calls" } }) });
    expect(result).toMatchObject({ commands: toRollBack, live: previous });
  });

  test("when the site can't be reached", async () => {
    const result = await run({
      health: () => {
        throw new Error("timed out");
      },
    });
    expect(result.error).toContain("timed out");
    expect(result).toMatchObject({ commands: toRollBack, live: previous });
  });

  test("when versions deploy moves traffic and then fails", async () => {
    const result = await run({ failing: "versions deploy" });
    expect(result.error).toContain("versions deploy exited with 1");
    expect(result).toMatchObject({ commands: toRollBack, live: previous });
  });

  test("on a second try after a pause when the first rollback is refused", async () => {
    const result = await run({ failing: "versions deploy", rollbacks: ["refused"] });
    expect(result).toMatchObject({ commands: [...toRollBack, "deployments status", "rollback"], live: previous, waited: 5_000 });
    expect(result.logs).toContain(`Rolled back to ${previous}.`);
    expect(result.logs).not.toContain("ROLLBACK FAILED");
  });

  test("and doesn't try again when the first rollback worked but reported a failure", async () => {
    const result = await run({ failing: "versions deploy", rollbacks: ["worked without saying so"] });
    expect(result).toMatchObject({ commands: [...toRollBack, "deployments status"], live: previous });
    expect(result.logs).toContain(`Rolled back to ${previous}.`);
    expect(result.logs).not.toContain("ROLLBACK FAILED");
  });

  test("and doesn't undo a deploy that goes live before the second try", async () => {
    const result = await run({ failing: "versions deploy", rollbacks: ["refused, then another deploy"] });
    expect(result).toMatchObject({ commands: [...toRollBack, "deployments status"], live: other });
    expect(result.logs).not.toContain("ROLLBACK FAILED");
  });

  test("and says so when both rollbacks fail", async () => {
    const result = await run({ health: () => new Response("", { status: 500 }), rollbacks: ["refused", "refused"] });
    expect(result.error).toContain("/health returned 500");
    expect(result).toMatchObject({
      commands: [...toRollBack, "deployments status", "rollback", "deployments status"],
      live: uploaded,
    });
    expect(result.logs).toContain(`ROLLBACK FAILED, ${uploaded} may still be live. Roll back to ${previous} by hand.`);
  });

  test("but leaves a version that another deploy made live", async () => {
    const result = await run({ afterDeploy: other, health: () => Response.json({ ok: true, version: other }) });
    expect(result.error).toContain(`reports version ${other}`);
    expect(result).toMatchObject({ commands: [...toDeploy, "deployments status"], live: other });
  });
});

describe("a deploy that can't start leaves the live version alone", () => {
  test.each([
    ["no version is live", []],
    ["traffic is split", [{ version_id: previous, percentage: 50 }, { version_id: other, percentage: 50 }]],
  ])("when %s", async (_, traffic) => {
    const result = await run({ traffic });
    expect(result.error).toContain("nothing to roll back to");
    expect(result.commands).toEqual(["deployments status"]);
  });

  test.each([
    ["deployments status", ["deployments status"]],
    ["d1 migrations", ["deployments status", "d1 migrations"]],
    ["versions upload", ["deployments status", "d1 migrations", "versions upload"]],
  ])("when %s fails", async (failing, commands) => {
    const result = await run({ failing });
    expect(result.error).toContain(`${failing} exited with 1`);
    expect(result).toMatchObject({ commands, live: previous });
  });
});

test("every check opens a new connection", async () => {
  const ports: (number | undefined)[] = [];
  const server = Bun.serve({
    port: 0,
    fetch: (request, self) => {
      ports.push(self.requestIP(request)?.port);
      return new Response("ok");
    },
  });
  try {
    for (let request = 0; request < 3; request++) await (await get(`${server.url}health`)).text();
    expect(new Set(ports).size).toBe(3);
  } finally {
    await server.stop(true);
  }
});
