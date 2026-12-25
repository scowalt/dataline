import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { accessSigner } from "./support/access.ts";
import { type App, audience, startApp } from "./support/client.ts";

let app: App;
beforeAll(async () => {
  app = await startApp();
}, 120_000);
afterAll(() => app.stop());

const pages = ["/", "/links", "/calls/0f8fad5b-d9cb-469f-a165-70867728950e"];
const past = Math.floor(Date.now() / 1000) - 10;

describe("Scott's pages", () => {
  test("open with a valid Access token", async () => {
    expect((await app.get("/")).status).toBe(200);
    expect((await app.get("/links")).status).toBe(200);
  });

  test.each([
    ["no token", async () => null],
    ["garbage", async () => "a.b.c"],
    ["another audience", async () => app.signer.sign({ aud: ["someone-else"] })],
    ["another issuer", async () => app.signer.sign({ iss: "https://evil.example" })],
    ["an expired token", async () => app.signer.sign({ exp: past })],
    ["no signing algorithm", async () => app.signer.sign({}, { alg: "none" })],
    ["another key with the same id", async () => (await accessSigner(app.sink.url, audience)).sign()],
    ["an unknown key id", async () => app.signer.sign({}, { kid: "rotated-away" })],
    ["a tampered payload", async () => {
      const [header, , signature] = app.owner.split(".");
      const forged = Buffer.from(JSON.stringify({ aud: [audience], iss: app.sink.url, exp: 4_000_000_000 })).toString("base64url");
      return `${header}.${forged}.${signature}`;
    }],
  ])("are refused with %s", async (_, token) => {
    const value = await token();
    const headers: Record<string, string> = value === null ? {} : { "cf-access-jwt-assertion": value };
    for (const path of pages) expect((await app.get(path, headers)).status).toBe(403);
    const posted = await app.form("/links", { name: "Intruder" }, { "cf-access-jwt-assertion": value ?? "" });
    expect(posted.status).toBe(403);
    expect(await app.worker.rows("SELECT * FROM links")).toHaveLength(0);
  });

  test("a form post from another origin is refused", async () => {
    const sam = await app.link("Sam");
    for (const origin of ["https://evil.example", "null", ""]) {
      expect((await app.form("/links", { name: "Intruder" }, { origin })).status).toBe(403);
      expect((await app.form("/links/revoke", { device: sam.id }, { origin })).status).toBe(403);
      expect((await app.form("/links/delete", { device: sam.id }, { origin })).status).toBe(403);
    }
    expect(await app.worker.rows("SELECT * FROM links")).toHaveLength(0);
    const [device] = await app.worker.rows(`SELECT revoked_at FROM devices WHERE id = '${sam.id}'`);
    expect(device).toEqual({ revoked_at: null });
  });

  test("a name must be given and short", async () => {
    for (const name of ["", "   ", "x".repeat(41)]) expect((await app.form("/links", { name })).status).toBe(400);
  });
});

test("/health answers anyone with the running version and nothing else", async () => {
  expect(await (await app.get("/health", {})).json()).toEqual({ ok: true, version: expect.stringMatching(/./) });
});

describe("without Access configuration", () => {
  test.each([{ ACCESS_AUD: "" }, { ACCESS_ISSUER: "" }])("Scott's pages are refused with %o", async (missing) => {
    const unconfigured = await startApp(missing);
    try {
      for (const path of pages) expect((await unconfigured.get(path)).status).toBe(403);
      expect((await unconfigured.form("/links", { name: "Sam" })).status).toBe(403);
      expect((await unconfigured.get("/health", {})).status).toBe(200);
    } finally {
      await unconfigured.stop();
    }
  }, 120_000);
});
