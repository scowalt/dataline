import { afterAll, beforeAll, expect, test } from "bun:test";
import { type App, startApp } from "./support/client.ts";

let app: App;
beforeAll(async () => { app = await startApp(); }, 120_000);
afterAll(() => app.stop());

const route = "/v1/native-errors";
const sink = "/i/v0/e/";
const sample = { code: "outbox_decode", platform: "macos", build: "0.2.2" };

test("a linked Mac can report a damaged file without updating its check-in or sending call details", async () => {
  const { token } = await app.link("Sam");
  const before = await app.worker.rows("SELECT * FROM devices");
  const response = await app.device(token, "POST", route, JSON.stringify(sample));
  expect(response.status).toBe(204);
  const sent = await app.sink.waitFor(sink, 1);
  expect(sent).toHaveLength(1);
  expect(sent[0]?.authorization).toBeNull();
  expect(JSON.parse(sent[0]?.body ?? "")).toEqual({
    api_key: "phc_test_project_key",
    event: "$exception",
    distinct_id: "dataline-native",
    timestamp: expect.any(String),
    properties: {
      $lib: "dataline-worker",
      $process_person_profile: false,
      $geoip_disable: true,
      $exception_level: "error",
      $exception_list: [{
        type: "DatalineOutboxDecodeError",
        value: "Could not decode a queued call report.",
        mechanism: { type: "native", handled: true, synthetic: true },
      }],
      native: true,
      ...sample,
    },
  });
  expect(await app.worker.rows("SELECT * FROM devices")).toEqual(before);
  expect(await app.worker.rows("SELECT * FROM calls")).toHaveLength(0);
});

test("missing, unknown and revoked tokens, malformed bodies and unsupported fields stay out of error tracking", async () => {
  const { token } = await app.link("Chris");
  const before = app.sink.received.length;
  const body = JSON.stringify(sample);
  expect((await app.get(route)).status).toBe(405);
  expect((await fetch(app.worker.url + route, { method: "POST", body })).status).toBe(401);
  expect((await app.device("unlinked", "POST", route, body)).status).toBe(401);
  for (const invalid of [
    "{", "[]", "null", "{}", JSON.stringify({ ...sample, provider: "Private ISP" }),
    JSON.stringify({ ...sample, platform: "ios" }), JSON.stringify({ ...sample, code: "wifi_down" }),
    JSON.stringify({ ...sample, code: ["outbox_read"] }), JSON.stringify({ ...sample, platform: null }),
    ...[1, "", "1..2", "1.2.3.4", "1\n", "1private", "1".repeat(33)].map((build) => JSON.stringify({ ...sample, build })),
  ]) {
    expect((await app.device(token, "POST", route, invalid)).status).toBe(400);
  }
  expect((await app.device(token, "POST", route, new Blob([body.padEnd(257)]).stream())).status).toBe(413);
  expect((await app.device(token, "DELETE", "/v1/device")).status).toBe(204);
  expect((await app.device(token, "POST", route, body)).status).toBe(401);
  expect(app.sink.received).toHaveLength(before);
});

test("the Worker limits each linked Mac separately and keeps the three failures distinct", async () => {
  const first = await app.link("Sam");
  const second = await app.link("Jamie");
  const before = app.sink.to(sink).length;
  for (const code of ["outbox_read", "outbox_write", "outbox_decode"]) {
    const body = JSON.stringify({ ...sample, code, build: "217" });
    expect((await app.device(first.token, "POST", route, body)).status).toBe(204);
  }
  expect((await app.device(first.token, "POST", route, JSON.stringify(sample))).status).toBe(429);
  expect((await app.device(second.token, "POST", route, JSON.stringify(sample))).status).toBe(204);
  const events = (await app.sink.waitFor(sink, before + 4)).slice(before);
  expect(events.map(({ body }) => JSON.parse(body).properties.$exception_list[0].type).sort()).toEqual([
    "DatalineOutboxDecodeError", "DatalineOutboxDecodeError", "DatalineOutboxReadError", "DatalineOutboxWriteError",
  ]);
});
