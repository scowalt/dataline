import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { type App, startApp } from "./support/client.ts";
import { report } from "./support/reports.ts";

let app: App;
beforeAll(async () => {
  app = await startApp();
}, 120_000);
afterAll(() => app.stop());

describe("linking", () => {
  test("loading the join page leaves the code usable, and it works once", async () => {
    const code = await app.invite("Sam");
    for (let i = 0; i < 2; i++) {
      const page = await app.get(`/join/${code}`, {});
      expect(page.status).toBe(200);
      expect(await page.text()).toContain(`href="dataline://link?code=${code}"`);
    }

    const first = await app.redeem(code);
    expect(first.status).toBe(200);
    const body = (await first.json()) as { token: string; sharingWith: string };
    expect(body.sharingWith).toBe("Scott");
    expect(Buffer.from(body.token, "base64url")).toHaveLength(32);

    expect((await app.redeem(code)).status).toBe(404);
    expect((await app.get(`/join/${code}`, {})).status).toBe(404);
  });

  test("a used, expired and unknown code get the same answer", async () => {
    const used = await app.invite("Sam");
    await app.redeem(used);
    const expired = await app.invite("Sam");
    await app.worker.sql("UPDATE links SET expires_at = 1");

    const answers = await Promise.all(
      [used, expired, "AAAAAAAAAAAAAAAAAAAAAA"].map(async (code) => {
        const response = await app.redeem(code);
        return [response.status, await response.text()];
      }),
    );
    expect(answers[0]![0]).toBe(404);
    expect(answers[1]).toEqual(answers[0]!);
    expect(answers[2]).toEqual(answers[0]!);
    expect((await app.get(`/join/${expired}`, {})).status).toBe(404);
  });

  test("two redemptions at once link one device", async () => {
    const code = await app.invite("Race");
    const statuses = (await Promise.all([app.redeem(code), app.redeem(code)])).map((response) => response.status);
    expect(statuses.sort()).toEqual([200, 404]);
    expect(await app.worker.rows("SELECT id FROM devices WHERE name = 'Race'")).toHaveLength(1);
  });

  test("codes and tokens are stored only as hashes", async () => {
    const code = await app.invite("Hashed");
    const stored = JSON.stringify(await app.worker.rows("SELECT * FROM links"));
    expect(stored).not.toContain(code);
    const { token } = (await (await app.redeem(code)).json()) as { token: string };
    expect(JSON.stringify(await app.worker.rows("SELECT * FROM devices"))).not.toContain(token);
  });

  test("a join link lasts 14 days", async () => {
    await app.worker.sql("DELETE FROM links");
    await app.invite("Sam");
    const [row] = await app.worker.rows("SELECT expires_at - unixepoch() AS lasts FROM links");
    expect(Math.abs(Number(row!.lasts) - 14 * 86400)).toBeLessThan(30);
  });
});

describe("a revoked device", () => {
  test("can't send anything after it ends sharing", async () => {
    const sam = await app.link("Sam");
    expect((await app.device(sam.token, "DELETE", "/v1/device")).status).toBe(204);
    expect((await app.put(sam.token, crypto.randomUUID(), report())).status).toBe(401);
    expect((await app.device(sam.token, "POST", "/v1/checkin", '{"appVersion":"1"}')).status).toBe(401);
    expect((await app.device(sam.token, "DELETE", "/v1/device")).status).toBe(401);
  });

  test("can be revoked from the devices page, and deleted with its reports", async () => {
    const sam = await app.link("Revoked");
    const id = crypto.randomUUID();
    expect((await app.put(sam.token, id, report())).status).toBe(204);

    const revoked = await app.form("/links/revoke", { device: sam.id });
    expect(revoked.status).toBe(303);
    expect(revoked.headers.get("location")).toBe("/links");
    expect((await app.put(sam.token, id, report())).status).toBe(401);
    expect((await app.get(`/calls/${id}`)).status).toBe(200);

    expect((await app.form("/links/delete", { device: sam.id })).status).toBe(303);
    expect((await app.get(`/calls/${id}`)).status).toBe(404);
    expect(await app.worker.rows(`SELECT id FROM calls WHERE device_id = '${sam.id}'`)).toHaveLength(0);
  });

  test("an unknown token is refused", async () => {
    expect((await app.put("not-a-token", crypto.randomUUID(), report())).status).toBe(401);
    expect((await fetch(`${app.worker.url}/v1/checkin`, { method: "POST", body: "{}" })).status).toBe(401);
  });
});

describe("check-ins", () => {
  test("show on the overview", async () => {
    const sam = await app.link("Checker");
    expect(await (await app.get("/")).text()).toContain("dataline hasn&#39;t checked in yet.");
    expect((await app.device(sam.token, "POST", "/v1/checkin", '{"appVersion":"0.2.0"}')).status).toBe(204);
    expect(await (await app.get("/")).text()).toContain("Last contact less than an hour ago.");
    await app.worker.sql(`UPDATE devices SET linked_at = unixepoch() - 6 * 86400, checked_in_at = unixepoch() - 5 * 86400 WHERE id = '${sam.id}'`);
    expect(await (await app.get("/")).text()).toContain("Last contact 5 days ago. Sharing may be paused, or the Mac may be asleep or offline.");
  });
});
