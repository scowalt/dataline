import { afterAll, beforeAll, beforeEach, describe, expect, test } from "bun:test";
import { alertsToken, type App, startApp } from "./support/client.ts";
import { modemDrops, report } from "./support/reports.ts";

const retry = "*/5 * * * *";
const daily = "23 9 * * *";

let app: App;
let sam: { token: string; id: string };
beforeAll(async () => {
  app = await startApp();
  sam = await app.link("Sam");
}, 120_000);
afterAll(() => app.stop());

beforeEach(async () => {
  app.sink.answer("/alert", 200);
  app.sink.answer("/clear", 200);
  await app.worker.sql("DELETE FROM calls");
  app.sink.received.length = 0;
});

const state = async (id: string) => (await app.worker.rows(`SELECT alert FROM calls WHERE id = '${id}'`))[0]?.alert;

const settled = async (id: string, expected: string) => {
  const deadline = Date.now() + 10_000;
  while ((await state(id)) !== expected && Date.now() < deadline) await Bun.sleep(100);
  expect(await state(id)).toBe(expected);
};

describe("alerts", () => {
  test("a finished call with trouble raises one P2 that names nothing", async () => {
    const id = crypto.randomUUID();
    await app.put(sam.token, id, report({ open: true, drops: modemDrops }));
    await app.put(sam.token, id, report({ drops: modemDrops }));
    const [raised] = await app.sink.waitFor("/alert", 1);
    expect(raised!.authorization).toBe(`Bearer ${alertsToken}`);
    expect(JSON.parse(raised!.body)).toEqual({
      key: `call:${id}`,
      sev: "P2",
      title: "A shared call had connection trouble",
      action: "Open the report for the likely cause and next steps",
      url: `${app.worker.url}/calls/${id}`,
    });
    await settled(id, "sent");

    await app.put(sam.token, id, report({ drops: modemDrops }));
    await app.worker.cron(retry);
    expect(app.sink.to("/alert")).toHaveLength(1);
  });

  test("an open call and a quiet call raise nothing", async () => {
    await app.put(sam.token, crypto.randomUUID(), report({ open: true, drops: modemDrops }));
    await app.put(sam.token, crypto.randomUUID(), report());
    await app.worker.cron(retry);
    expect(app.sink.to("/alert")).toHaveLength(0);
  });

  test("a failed alert is retried by the cron until the router takes it, then never again", async () => {
    app.sink.answer("/alert", 500);
    const id = crypto.randomUUID();
    expect((await app.put(sam.token, id, report({ drops: modemDrops }))).status).toBe(204);
    await app.sink.waitFor("/alert", 1);
    await Bun.sleep(500);
    await app.worker.cron(retry);
    expect(app.sink.to("/alert")).toHaveLength(2);
    expect(await state(id)).toBe("owed");

    app.sink.answer("/alert", 200);
    await app.worker.cron(retry);
    await app.worker.cron(retry);
    await app.put(sam.token, id, report({ drops: modemDrops }));
    expect(app.sink.to("/alert")).toHaveLength(3);
    await settled(id, "sent");
  });

  test("opening the report clears the alert, once", async () => {
    const id = crypto.randomUUID();
    await app.put(sam.token, id, report({ drops: modemDrops }));
    await settled(id, "sent");

    await fetch(`${app.worker.url}/calls/${id}`, { method: "HEAD", headers: { "cf-access-jwt-assertion": app.owner } });
    await app.get(`/calls/${id}`, {});
    expect(await state(id)).toBe("sent");

    expect((await app.get(`/calls/${id}`)).status).toBe(200);
    const [cleared] = await app.sink.waitFor("/clear", 1);
    expect(JSON.parse(cleared!.body)).toEqual({ key: `call:${id}` });
    await settled(id, "cleared");

    await app.get(`/calls/${id}`);
    await app.put(sam.token, id, report({ drops: modemDrops }));
    await app.worker.cron(retry);
    expect(app.sink.to("/clear")).toHaveLength(1);
    expect(app.sink.to("/alert")).toHaveLength(1);
  });

  test("a failed clear is retried", async () => {
    app.sink.answer("/clear", 503);
    const id = crypto.randomUUID();
    await app.put(sam.token, id, report({ drops: modemDrops }));
    await settled(id, "sent");
    await app.get(`/calls/${id}`);
    await app.sink.waitFor("/clear", 1);
    expect(await state(id)).toBe("clearing");

    app.sink.answer("/clear", 200);
    await app.worker.cron(retry);
    await settled(id, "cleared");
  });

  test("a report Scott has already opened isn't alerted later", async () => {
    app.sink.answer("/alert", 500);
    const id = crypto.randomUUID();
    await app.put(sam.token, id, report({ drops: modemDrops }));
    await app.sink.waitFor("/alert", 1);
    await app.get(`/calls/${id}`);
    await settled(id, "cleared");

    app.sink.answer("/alert", 200);
    await app.worker.cron(retry);
    expect(app.sink.to("/alert")).toHaveLength(1);
  });

  test("deleting a device clears its open alerts", async () => {
    const gone = await app.link("Gone");
    const id = crypto.randomUUID();
    await app.put(gone.token, id, report({ drops: modemDrops }));
    await settled(id, "sent");
    await app.form("/links/delete", { device: gone.id });
    const [cleared] = await app.sink.waitFor("/clear", 1);
    expect(JSON.parse(cleared!.body)).toEqual({ key: `call:${id}` });
  });
});

describe("linked Macs", () => {
  const expectReconciliation = async (path: "/alert" | "/clear") => {
    app.sink.received.length = 0;
    await app.worker.cron(daily);
    const requests = app.sink.received.filter(({ path }) => path === "/alert" || path === "/clear");
    const key = "dataline:quiet-macs";
    const body = path === "/clear" ? { key } : {
      key,
      sev: "P2",
      title: "No contact from a linked Mac for over 3 days",
      action: "Check the call reports overview. Sharing may be paused, or the Mac may be asleep or offline.",
      url: `${app.worker.url}/`,
    };
    expect(requests.map((request) => ({ ...request, body: JSON.parse(request.body) }))).toEqual([
      { path, query: "", method: "POST", authorization: `Bearer ${alertsToken}`, body },
    ]);
  };

  test("a link without a first check-in ages from linking and recovers on check-in", async () => {
    const device = await app.link("New");
    await expectReconciliation("/clear");
    await app.worker.sql(`UPDATE devices SET linked_at = unixepoch() - 4 * 86400 WHERE id = '${device.id}'`);
    await expectReconciliation("/alert");
    expect(await (await app.get("/")).text()).toContain("Linked 4 days ago. dataline hasn&#39;t checked in yet. Sharing may be paused");
    await app.worker.cron(retry);
    expect(app.sink.to("/alert")).toHaveLength(1);
    expect(app.sink.to("/clear")).toHaveLength(0);

    expect((await app.device(device.token, "POST", "/v1/checkin", '{"appVersion":"1"}')).status).toBe(204);
    await expectReconciliation("/clear");
    expect(await (await app.get("/")).text()).not.toContain("Sharing may be paused");
  });

  test("only one alert covers all quiet Macs, with retries until the last one is revoked or deleted", async () => {
    const first = await app.link("First");
    const second = await app.link("Second");
    await app.worker.sql(`UPDATE devices SET linked_at = unixepoch() - 7 * 86400, checked_in_at = unixepoch() - 4 * 86400
                          WHERE id IN ('${first.id}', '${second.id}')`);
    app.sink.answer("/alert", 503);
    await expectReconciliation("/alert");
    app.sink.answer("/alert", 200);
    await expectReconciliation("/alert");
    expect((await app.form("/links/revoke", { device: first.id })).status).toBe(303);
    await expectReconciliation("/alert");
    expect((await app.form("/links/delete", { device: second.id })).status).toBe(303);
    app.sink.answer("/clear", 503);
    await expectReconciliation("/clear");
    app.sink.answer("/clear", 200);
    await expectReconciliation("/clear");
  });

  test("receiving a report or its update counts as contact without restarting retention", async () => {
    const { token, id } = await app.link("Reporting");
    const call = crypto.randomUUID();
    await app.worker.sql(`UPDATE devices SET linked_at = unixepoch() - 8 * 86400, checked_in_at = unixepoch() - 6 * 86400 WHERE id = '${id}'`);
    expect((await app.put(token, call, "{}")).status).toBe(400);
    await expectReconciliation("/alert");
    expect((await app.put(token, call, report({ day: "2025-01-01", open: true }))).status).toBe(204);
    await expectReconciliation("/clear");
    expect(await (await app.get("/")).text()).not.toContain("Sharing may be paused");

    await app.worker.sql(`UPDATE calls SET received_at = unixepoch() - 4 * 86400 WHERE id = '${call}'`);
    await expectReconciliation("/alert");
    expect(await (await app.get("/")).text()).toContain("Last contact 4 days ago. Sharing may be paused");
    expect(await (await app.get("/links")).text()).toContain("last contact 4 days ago");
    expect((await app.put(token, call, report({ day: "2025-01-01" }))).status).toBe(204);
    await expectReconciliation("/clear");
    expect(await app.worker.rows(`SELECT id FROM calls WHERE id = '${call}' AND received_at < unixepoch() - 3 * 86400`)).toHaveLength(1);
  });
});

describe("upkeep", () => {
  test("deletes reports older than 180 days and expired codes, then sends the heartbeat", async () => {
    const old = crypto.randomUUID();
    const kept = crypto.randomUUID();
    await app.put(sam.token, old, report({ drops: modemDrops }));
    await app.put(sam.token, kept, report());
    await settled(old, "sent");
    await app.worker.sql(`UPDATE calls SET received_at = unixepoch() - 181 * 86400 WHERE id = '${old}'`);
    await app.worker.sql(`UPDATE calls SET received_at = unixepoch() - 179 * 86400 WHERE id = '${kept}'`);
    await app.invite("Fresh");
    await app.worker.sql("INSERT INTO links (code_hash, name, expires_at) VALUES ('stale', 'Stale', 1)");

    await app.worker.cron(daily);

    expect((await app.worker.rows("SELECT id FROM calls")).map((row) => row.id)).toEqual([kept]);
    expect((await app.worker.rows("SELECT name FROM links")).map((row) => row.name)).toEqual(["Fresh"]);
    expect(JSON.parse(app.sink.to("/clear")[0]!.body)).toEqual({ key: `call:${old}` });
    const [beat] = app.sink.to("/heartbeat/dataline/upkeep");
    expect(beat).toMatchObject({ method: "POST", query: "?every=1d", authorization: `Bearer ${alertsToken}` });
  });
});

describe("error tracking", () => {
  test("reports a failure by its route, without the code or token", async () => {
    const broken = await startApp();
    try {
      const code = await broken.invite("Sam");
      await broken.worker.sql("DROP TABLE links");
      const failed = await broken.get(`/join/${code}`, {});
      expect(failed.status).toBe(500);
      expect(await failed.text()).toContain("If it keeps happening, tell Scott.");
      const [event] = await broken.sink.waitFor("/i/v0/e/", 1);
      const body = JSON.parse(event!.body);
      expect(body.event).toBe("$exception");
      expect(body.properties.$lib).toBe("dataline-worker");
      expect(body.properties.transaction).toBe("GET /join/{code}");
      expect(event!.body).not.toContain(code);
    } finally {
      await broken.stop();
    }
  }, 120_000);
});
