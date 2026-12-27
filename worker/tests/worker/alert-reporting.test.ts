import { Database, type SQLQueryBindings } from "bun:sqlite";
import { afterEach, expect, mock, spyOn, test } from "bun:test";
import worker from "../../dist/Main.js";
import { modemDrops, report } from "./support/reports.ts";

const schema = await Bun.file(new URL("../../migrations/0001_call_reports.sql", import.meta.url)).text();
const retry = { cron: "*/5 * * * *" };
const call = crypto.randomUUID();
const token = crypto.randomUUID();
const hash = new Bun.CryptoHasher("sha256").update(token).digest("hex");
const tracking = "https://tracking.test/i/v0/e/";
const router = "https://alerts.test";

afterEach(() => mock.restore());

function app(db: Database) {
  db.exec(schema);
  db.query("INSERT INTO devices (id, name, token_hash, linked_at) VALUES ('test-device', 'Sam', ?, unixepoch())").run(hash);
  const env = {
    DB: {
      prepare: (sql: string) => ({
        bind: (...args: SQLQueryBindings[]) => ({
          all: async () => ({ results: db.query(sql).all(...args) }),
          run: async () => ({ meta: db.query(sql).run(...args) }),
        }),
      }),
      batch: (statements: { run(): Promise<unknown> }[]) => Promise.all(statements.map((statement) => statement.run())),
    },
    ALERTS_URL: router,
    ALERTS_TOKEN: "test-alerts-token",
    ERROR_TRACKING_HOST: "https://tracking.test",
    ERROR_TRACKING_KEY: "test-project",
  };
  const pending: Promise<string>[] = [];
  const context = {
    waitUntil(work: Promise<void>) {
      pending.push(work.then(() => "fulfilled", () => "rejected"));
    },
  };
  const drain = async () => {
    const results = [];
    for (const promise of pending) results.push(await promise);
    pending.length = 0;
    return results;
  };
  const put = (body = report({ drops: modemDrops })) => {
    const request = new Request(`https://example.test/v1/calls/${call}?private=query`, {
      method: "PUT",
      headers: { authorization: `Bearer ${token}` },
      body: JSON.stringify(body),
    });
    return worker.fetch(request, env, context);
  };
  const nativeError = () => worker.fetch(new Request("https://example.test/v1/native-errors", {
    method: "POST",
    headers: { authorization: `Bearer ${token}` },
    body: JSON.stringify({ code: "outbox_write", platform: "macos", build: "42" }),
  }), env, context);
  const cron = (schedule = retry) => worker.scheduled(schedule, env, context);
  const state = () => db.query("SELECT alert, alert_claimed_at FROM calls").get();
  const events: string[] = [];
  const requests: string[] = [];
  const answer = new Map<string, number | Error>();
  const logs = spyOn(console, "log").mockImplementation(() => {});
  spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const url = String(input);
    requests.push(url);
    const reply = answer.get(url) ?? 200;
    if (url === tracking) {
      events.push(String(init?.body));
      answer.delete(url);
    }
    if (reply instanceof Error) throw reply;
    return new Response("private response", { status: reply });
  });
  return { env, put, nativeError, cron, drain, state, events, requests, answer, logs };
}

function expectEvent(events: string[], handler: string, transaction: string, type: string, value: string) {
  expect(events).toHaveLength(1);
  expect(JSON.parse(events[0]!)).toEqual({
    api_key: "test-project",
    event: "$exception",
    distinct_id: "dataline-worker",
    timestamp: expect.any(String),
    properties: {
      $lib: "dataline-worker",
      $exception_level: "error",
      $process_person_profile: false,
      environment: "production",
      handler,
      transaction,
      $exception_list: [{ type, value, mechanism: { type: handler, handled: handler === "router", synthetic: true } }],
    },
  });
}

test("a background claim failure keeps the 204 and reports once; a failed cron still rejects", async () => {
  using db = new Database(":memory:");
  const { put, cron, drain, state, events, requests, logs } = app(db);
  db.exec(`CREATE TRIGGER fail_claim BEFORE UPDATE OF alert_claimed_at ON calls
    BEGIN SELECT RAISE(ABORT, 'Sam ${call} test-device ${token} Example ISP'); END`);
  expect((await put()).status).toBe(204);
  const background = await drain();
  expect(state()).toEqual({ alert: "owed", alert_claimed_at: null });
  expectEvent(events, "background", "alert_raise", "AlertWorkError", "Background alert_raise failed");
  expect(background).toEqual(["rejected", "fulfilled"]);
  events.length = 0;
  await expect(cron()).rejects.toThrow();
  await drain();
  expectEvent(events, "scheduled", `cron ${retry.cron}`, "AlertWorkError", "Alert retry failed");
  expect(JSON.stringify(logs.mock.calls)).not.toContain("Sam");
  db.exec("DROP TRIGGER fail_claim");
  await cron();
  await drain();
  expect(state()).toEqual({ alert: "sent", alert_claimed_at: null });
  expect(requests).toEqual([tracking, tracking, `${router}/alert`]);
});

test("a rejected alert and a failed error report leave the alert available for retry", async () => {
  using db = new Database(":memory:");
  const { put, cron, drain, state, events, requests, answer, logs } = app(db);
  answer.set(`${router}/alert`, 503);
  answer.set(tracking, new Error("private transport error"));
  expect((await put()).status).toBe(204);
  expect(await drain()).not.toContain("rejected");
  expect(state()).toEqual({ alert: "owed", alert_claimed_at: null });
  expectEvent(events, "router", "alert_raise", "AlertSendError", "alert_raise: HTTP 503");
  expect(logs.mock.calls).toEqual([['{"event":"alert_raise_rejected_503"}'], ['{"event":"error_tracking_unreachable"}']]);
  answer.clear();
  await cron();
  await cron();
  await drain();
  expect(state()).toEqual({ alert: "sent", alert_claimed_at: null });
  expect(requests).toEqual([`${router}/alert`, tracking, `${router}/alert`]);
});

test("an unreachable router still retries a clear when error reporting is disabled", async () => {
  using db = new Database(":memory:");
  const { put, cron, drain, state, events, requests, answer, env } = app(db);
  expect((await put(report())).status).toBe(204);
  db.exec("UPDATE calls SET alert = 'clearing'");
  answer.set(`${router}/clear`, new Error(`Sam ${call} ${token}`));
  answer.set(tracking, 500);
  await cron();
  await drain();
  expectEvent(events, "router", "alert_clear", "AlertSendError", "alert_clear: unreachable");
  env.ERROR_TRACKING_KEY = "";
  await cron();
  await drain();
  expect(state()).toEqual({ alert: "clearing", alert_claimed_at: null });
  answer.clear();
  await cron();
  await drain();
  expect(state()).toEqual({ alert: "cleared", alert_claimed_at: null });
  expect(requests).toEqual([`${router}/clear`, tracking, `${router}/clear`, `${router}/clear`]);
});

test("a missed daily heartbeat reports only the operation and status", async () => {
  using db = new Database(":memory:");
  const { cron, drain, events, requests, answer } = app(db);
  const heartbeat = `${router}/heartbeat/dataline/upkeep?every=1d`;
  answer.set(heartbeat, 502);
  await cron({ cron: "23 9 * * *" });
  await drain();
  expectEvent(events, "router", "heartbeat", "AlertSendError", "heartbeat: HTTP 502");
  expect(requests).toEqual([`${router}/clear`, heartbeat, tracking]);
});

test("native reporting failures never send a second error, log the input or schedule a retry", async () => {
  using db = new Database(":memory:");
  const { env, nativeError, drain, requests, answer, logs } = app(db);
  answer.set(tracking, new Error("private transport error"));
  expect((await nativeError()).status).toBe(204);
  expect(await drain()).toEqual(["fulfilled"]);
  answer.set(tracking, 500);
  expect((await nativeError()).status).toBe(204);
  expect(await drain()).toEqual(["fulfilled"]);
  env.ERROR_TRACKING_KEY = "";
  expect((await nativeError()).status).toBe(204);
  expect(await drain()).toEqual([]);
  db.exec("DROP TABLE devices");
  expect((await nativeError()).status).toBe(503);
  expect(await drain()).toEqual([]);
  expect(requests).toEqual([tracking, tracking]);
  expect(logs.mock.calls).toEqual([]);
});

test("invalid reports and healthy deliveries do not produce exceptions", async () => {
  using db = new Database(":memory:");
  const { put, drain, requests } = app(db);
  expect((await put({ ...report(), schemaVersion: -1 })).status).toBe(400);
  expect((await put()).status).toBe(204);
  await drain();
  expect(requests).toEqual([`${router}/alert`]);
});
