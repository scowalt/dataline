import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { type App, startApp } from "./support/client.ts";
import { modemDrops, report } from "./support/reports.ts";

let app: App;
let sam: { token: string; id: string };
beforeAll(async () => {
  app = await startApp();
  sam = await app.link("Sam");
}, 120_000);
afterAll(() => app.stop());

const stored = async (id: string) => (await app.worker.rows(`SELECT device_id, ended_at, report FROM calls WHERE id = '${id}'`))[0];

describe("uploads", () => {
  test("a repeated upload updates the one stored call", async () => {
    const id = crypto.randomUUID();
    expect((await app.put(sam.token, id, report({ open: true, drops: modemDrops.slice(0, 1) }))).status).toBe(204);
    expect((await app.put(sam.token, id.toUpperCase(), report({ drops: modemDrops }))).status).toBe(204);
    expect((await app.put(sam.token, id, report({ drops: modemDrops }))).status).toBe(204);

    const rows = await app.worker.rows(`SELECT report FROM calls WHERE id = '${id}'`);
    expect(rows).toHaveLength(1);
    expect(JSON.parse(String(rows[0]!.report)).incidents).toHaveLength(2);
  });

  test("an open report arriving after the finished one changes nothing", async () => {
    const id = crypto.randomUUID();
    await app.put(sam.token, id, report({ drops: modemDrops }));
    const before = await stored(id);
    expect((await app.put(sam.token, id, report({ open: true }))).status).toBe(204);
    expect(await stored(id)).toEqual(before!);
  });

  test("one device can't read or replace another's call", async () => {
    const other = await app.link("Other");
    const id = crypto.randomUUID();
    await app.put(sam.token, id, report({ drops: modemDrops }));
    const before = await stored(id);

    const response = await app.put(other.token, id, report());
    expect(response.status).toBe(404);
    expect(await response.text()).not.toContain("Example ISP");
    expect(await stored(id)).toEqual(before!);
    expect((await app.device(other.token, "GET", `/v1/calls/${id}`)).status).toBe(405);
  });

  test("fields outside the contract are not stored", async () => {
    const id = crypto.randomUUID();
    await app.put(sam.token, id, { ...report(), ssid: "SecretNetworkName", publicIp: "203.0.113.9" });
    const row = await stored(id);
    expect(String(row!.report)).not.toContain("SecretNetworkName");
    expect(String(row!.report)).not.toContain("203.0.113.9");
  });
});

describe("bad bodies", () => {
  const count = async () => Number((await app.worker.rows("SELECT COUNT(*) AS n FROM calls"))[0]!.n);

  test.each([
    ["not JSON", "{nope"],
    ["empty", ""],
    ["an array", "[]"],
    ["another schema", JSON.stringify({ ...report(), schemaVersion: 2 })],
    ["a missing field", JSON.stringify({ ...report(), legs: undefined })],
    ["a wrong type", JSON.stringify({ ...report(), vpn: "yes" })],
    ["deep nesting", "[".repeat(100_000) + "]".repeat(100_000)],
    ["too many series rows", JSON.stringify(report({ drops: modemDrops })).replace('"series":[', '"series":[' + "[0,null,null,null,null,null],".repeat(200))],
  ])("%s is a 400 and is not stored", async (_, body) => {
    const before = await count();
    expect((await app.put(sam.token, crypto.randomUUID(), body)).status).toBe(400);
    expect(await count()).toBe(before);
  });

  test("more than 256 KB is refused and not stored, with or without a declared length", async () => {
    const before = await count();
    const big = JSON.stringify({ ...report(), padding: "x".repeat(262_144) });
    expect((await app.put(sam.token, crypto.randomUUID(), big)).status).toBe(413);
    const streamed = new Blob([big]).stream();
    expect((await app.device(sam.token, "PUT", `/v1/calls/${crypto.randomUUID()}`, streamed)).status).toBe(413);
    expect(await count()).toBe(before);
  });

  test("just under 256 KB is accepted", async () => {
    const body = JSON.stringify({ ...report(), padding: "" });
    const padded = body.replace('"padding":""', `"padding":"${"x".repeat(262_144 - body.length)}"`);
    expect(padded).toHaveLength(262_144);
    expect((await app.put(sam.token, crypto.randomUUID(), padded)).status).toBe(204);
  });

  test("the public and device routes cap their bodies too", async () => {
    const long = "x".repeat(10_000);
    expect((await app.redeem(long)).status).toBe(413);
    expect((await app.device(sam.token, "POST", "/v1/checkin", long)).status).toBe(413);
    expect((await fetch(`${app.worker.url}/v1/link`, { method: "POST", body: "[" })).status).toBe(400);
  });
});

describe("times", () => {
  test.each(["2100-12-31T23:59:59-18:00", "2000-01-01T00:00:00+05:00"])("%s is out of range once its offset is applied", async (startedAt) => {
    const id = crypto.randomUUID();
    const response = await app.put(sam.token, id, { ...report({ drops: modemDrops }), startedAt });
    expect(response.status).toBe(400);
    expect(await stored(id)).toBeUndefined();
    expect((await app.get("/")).status).toBe(200);
  });

  test("one stored row that can't be read doesn't take down the overview or the devices page", async () => {
    const lone = await app.link("Unreadable");
    const readable = crypto.randomUUID();
    const unreadable = crypto.randomUUID();
    await app.put(lone.token, readable, report({ drops: modemDrops }));
    await app.put(lone.token, unreadable, report({ day: "2026-12-28", drops: modemDrops }));
    await app.worker.sql(`UPDATE calls SET report = json_set(report, '$.startedAt', 'never') WHERE id = '${unreadable}'`);

    const overview = await app.get("/");
    expect(overview.status).toBe(200);
    const html = await overview.text();
    expect(html).toContain(`/calls/${readable}`);
    expect(html).not.toContain(`/calls/${unreadable}`);
    expect((await app.get("/links")).status).toBe(200);
    const [event] = await app.sink.waitFor("/i/v0/e/", 1);
    expect(event!.body).toContain("can't be read: 1 of them, the first at startedAt");
    expect(event!.body).not.toContain("Example ISP");

    await app.worker.sql(`DELETE FROM calls WHERE id = '${unreadable}'`);
  });

  test.each([
    ["isn't JSON", "'{nope'"],
    ["has a drop that isn't an object", `json_set(report, '$.incidents', json('["x"]'))`],
  ])("a stored row that %s is skipped, and its page says so", async (_, damaged) => {
    const lone = await app.link("Damaged");
    const readable = crypto.randomUUID();
    const unreadable = crypto.randomUUID();
    await app.put(lone.token, readable, report({ drops: modemDrops }));
    await app.put(lone.token, unreadable, report({ day: "2026-12-28", drops: modemDrops }));
    await app.worker.sql(`UPDATE calls SET report = ${damaged} WHERE id = '${unreadable}'`);

    const overview = await app.get("/");
    expect(overview.status).toBe(200);
    const html = await overview.text();
    expect(html).toContain(`/calls/${readable}`);
    expect(html).not.toContain(`/calls/${unreadable}`);

    const page = await app.get(`/calls/${unreadable}`);
    expect(page.status).toBe(200);
    expect(await page.text()).toContain("This report can&#39;t be read");

    await app.worker.sql(`DELETE FROM calls WHERE id = '${unreadable}'`);
  });
});

describe("a drop's own link", () => {
  test("is kept, and both pages use it instead of the call's", async () => {
    const moved = await app.link("Moved");
    const id = crypto.randomUUID();
    const drops = [{ at: 600, seconds: 40, culprit: { kind: "router" as const }, linkLost: null, link: "wired" as const }];
    expect((await app.put(moved.token, id, report({ link: "wifi", drops }))).status).toBe(204);
    expect(JSON.parse(String((await stored(id))!.report)).incidents[0].link).toBe("wired");

    expect(await (await app.get(`/calls/${id}`)).text()).toContain("cable or router cut out once");
    expect(await (await app.get("/")).text()).toContain("Cable or router");
  });

  test("when absent leaves the report reading by the call's link", async () => {
    const id = crypto.randomUUID();
    const body = report({ link: "wired", drops: [{ at: 600, seconds: 40, culprit: { kind: "router" as const }, linkLost: false }] });
    expect(body.incidents[0]).not.toHaveProperty("link");
    expect((await app.put(sam.token, id, body)).status).toBe(204);
    expect(JSON.parse(String((await stored(id))!.report)).incidents[0].link).toBeNull();
    expect(await (await app.get(`/calls/${id}`)).text()).toContain("still connected by cable");
  });
});

describe("a lost cable", () => {
  test("is kept, and both pages send Scott to the cable", async () => {
    const wired = await app.link("Wired");
    const id = crypto.randomUUID();
    const drops = [{ at: 600, seconds: 40, culprit: { kind: "router" as const }, linkLost: true }];
    expect((await app.put(wired.token, id, report({ link: "wired", drops }))).status).toBe(204);
    expect(JSON.parse(String((await stored(id))!.report)).incidents[0].linkLost).toBe(true);

    const page = await (await app.get(`/calls/${id}`)).text();
    expect(page).toContain("Check the cable between the Mac and the router");
    expect(page).not.toContain("still connected");
    const overview = await (await app.get("/")).text();
    expect(overview).toContain("Cable or router");
    expect(overview).toContain("Check the cable between the Mac and the router");
  });
});

describe("escaping", () => {
  const attack = `"'><script>alert(1)</script><img src=x onerror=alert(2)>`;

  const assertSafe = async (path: string) => {
    const response = await app.get(path);
    expect(response.status).toBe(200);
    const html = await response.text();
    expect(html).not.toContain("<script");
    expect(html).not.toContain("<img");
    expect(response.headers.get("content-security-policy")).toStartWith("default-src 'none'; style-src 'nonce-");
    return html;
  };

  test("every string in a report is escaped on both pages", async () => {
    const hostile = await app.link(attack.slice(0, 40));
    const body = report({ drops: modemDrops });
    body.app = attack;
    body.appVersion = attack;
    body.provider.name = attack;
    for (const leg of body.legs) leg.address = attack;
    for (const incident of body.incidents) for (const hop of incident.traces[0]!.hops) hop.address = attack;
    const id = crypto.randomUUID();
    expect((await app.put(hostile.token, id, body)).status).toBe(204);
    expect((await app.device(hostile.token, "POST", "/v1/checkin", JSON.stringify({ appVersion: attack.slice(0, 60) }))).status).toBe(204);

    const page = await assertSafe(`/calls/${id}`);
    expect(page).toContain("&lt;script&gt;alert(1)");
    await assertSafe("/");
    await assertSafe("/links");
  });

  test("markup where a fixed value belongs is refused", async () => {
    const valid = report({ drops: modemDrops });
    const incident = valid.incidents[0]!;
    const variants = [
      { ...valid, timeZone: attack },
      { ...valid, link: attack },
      { ...valid, startedAt: attack },
      { ...valid, endedAt: attack },
      { ...valid, legs: [{ leg: attack, address: null, answeredWhenHealthy: true }] },
      { ...valid, incidents: [{ ...incident, kind: attack }] },
      { ...valid, incidents: [{ ...incident, culprit: { kind: attack } }] },
      { ...valid, incidents: [{ ...incident, culprit: { kind: "undetermined", reason: attack } }] },
      { ...valid, incidents: [{ ...incident, startedAt: attack }] },
      { ...valid, incidents: [{ ...incident, series: [[attack, null, null, null, null, null]] }] },
      { ...valid, incidents: [{ ...incident, traces: [{ at: attack, hops: [] }] }] },
    ];
    for (const variant of variants) {
      expect((await app.put(sam.token, crypto.randomUUID(), variant)).status).toBe(400);
    }
  });
});

describe("pages", () => {
  test("the report page reads as the headline, reason, steps, drops and measurements", async () => {
    const id = crypto.randomUUID();
    await app.put(sam.token, id, report({ drops: modemDrops }));
    const html = await (await app.get(`/calls/${id}`)).text();
    expect(html).toContain("Sam&#39;s modem or the ISP&#39;s line had trouble twice");
    expect(html).toContain("Tue Dec 29, 2:00 to 2:47 PM (New York time)");
    expect(html).toContain("The modem still answered during a drop");
    expect(html).toContain("What to have Sam do");
    expect(html).toContain("2:14:08 PM");
    expect(html).toContain("1 min 33 s");
    expect(html).toContain("All measurements");
    expect(html).toContain("Example ISP (AS64500)");
  });

  test.each([
    [{ kind: "wifi" }, "cut out once", "between the Mac and the router"],
    [{ kind: "wifiOrRouter" }, "Wi‑Fi or router cut out once", "lost its Wi‑Fi connection, and dataline couldn&#39;t tell"],
    [{ kind: "router" }, "router cut out once", "The Wi‑Fi network disappeared while the signal was good"],
    [{ kind: "modemOrLine", homeBoxAnswered: true }, "modem or the ISP&#39;s line cut out once", "points to the line more than the modem"],
    [{ kind: "modemOrLine", homeBoxAnswered: false }, "modem or the ISP&#39;s line cut out once", "weak evidence"],
    [{ kind: "modemOrLine", homeBoxAnswered: null }, "modem or the ISP&#39;s line cut out once", "no separate modem to check"],
    [{ kind: "isp" }, "The ISP&#39;s network cut out once", "in the ISP&#39;s own network"],
    [{ kind: "undetermined", reason: "noHealthyBaseline" }, "cause isn&#39;t clear", "already down"],
    [{ kind: "undetermined", reason: "routerNeverAnswered" }, "cause isn&#39;t clear", "even when all is well"],
    [{ kind: "undetermined", reason: "ispEdgeUnknown" }, "cause isn&#39;t clear", "can&#39;t be told apart"],
    [{ kind: "undetermined", reason: "vpn" }, "cause isn&#39;t clear", "A VPN hid the path"],
    [{ kind: "undetermined", reason: "notEnoughEvidence" }, "cause isn&#39;t clear", "worked earlier in the call"],
    [{ kind: "undetermined", reason: "phoneHotspot" }, "cause isn&#39;t clear", "on a phone&#39;s hotspot"],
  ] as const)("the report page for %o names it and says why", async (culprit, headline, why) => {
    const id = crypto.randomUUID();
    expect((await app.put(sam.token, id, report({ drops: [{ at: 848, seconds: 93, culprit }] }))).status).toBe(204);
    const html = await (await app.get(`/calls/${id}`)).text();
    expect(html).toContain(headline);
    expect(html).toContain(why);
    expect(html).toContain("What to have Sam do");
    expect((await app.get("/")).status).toBe(200);
  });

  test("wifiOrRouter has its own row on the overview", async () => {
    const robin = await app.link("Robin");
    for (const day of ["2026-12-15", "2026-12-23"]) {
      await app.put(robin.token, crypto.randomUUID(), report({ day, drops: [{ at: 848, seconds: 93, culprit: { kind: "wifiOrRouter" } }] }));
    }
    const html = await (await app.get("/")).text();
    expect(html).toContain("All 2 of Robin&#39;s drops were the Wi‑Fi or the router");
    expect(html).toMatch(/<span>Wi‑Fi or router<\/span><svg[^>]*><rect[^>]*><\/rect><\/svg><span class="n">2<\/span>/);
  });

  test("the overview reads the stored summaries", async () => {
    const pat = await app.link("Pat");
    const days = ["2026-12-15", "2026-12-23", "2026-12-29"];
    for (const day of days) await app.put(pat.token, crypto.randomUUID(), report({ day, drops: modemDrops.slice(0, 1) }));
    await app.put(pat.token, crypto.randomUUID(), report({ day: "2026-12-28" }));
    const html = await (await app.get("/")).text();
    expect(html).toContain("All 3 of Pat&#39;s drops were the modem or the ISP&#39;s line");
    expect(html).toContain("Pat&#39;s calls, Dec 15 to Dec 29.");
    expect(html).toContain("Contact the ISP and ask for a line check");
    expect(html).toContain("No trouble");
  });

  test("an unknown call is a 404", async () => {
    expect((await app.get(`/calls/${crypto.randomUUID()}`)).status).toBe(404);
  });
});
