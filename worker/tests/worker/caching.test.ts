import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { type App, startApp } from "./support/client.ts";
import { report } from "./support/reports.ts";

let app: App;
beforeAll(async () => {
  app = await startApp();
}, 300_000);
afterAll(() => app.stop());

async function expectUntransformedHtml(status: number, response: Response) {
  expect([response.status, response.headers.get("content-type"), response.headers.get("cache-control")]).toEqual([
    status,
    "text/html; charset=utf-8",
    "no-store, no-transform",
  ]);
  await response.arrayBuffer();
}

describe("no HTML response lets a proxy rewrite it", () => {
  test("Scott's pages, sign-in refusals and missing pages", async () => {
    const sam = await app.link("Sam");
    const id = crypto.randomUUID();
    expect((await app.put(sam.token, id, report())).status).toBe(204);

    await expectUntransformedHtml(200, await app.get("/"));
    await expectUntransformedHtml(200, await app.get("/links"));
    await expectUntransformedHtml(200, await app.form("/links", { name: "Sam" }));
    await expectUntransformedHtml(400, await app.form("/links", { name: "" }));
    await expectUntransformedHtml(200, await app.get(`/calls/${id}`));
    await expectUntransformedHtml(404, await app.get(`/calls/${crypto.randomUUID()}`));
    await expectUntransformedHtml(403, await app.get("/", {}));
    await expectUntransformedHtml(403, await app.form("/links", { name: "Sam" }, { origin: "https://elsewhere.example" }));
    await expectUntransformedHtml(404, await app.get("/nothing-here", {}));

    await app.worker.sql(`UPDATE calls SET report = 'not json' WHERE id = '${id}'`);
    await expectUntransformedHtml(200, await app.get(`/calls/${id}`));
  });

  test("the setup page and its errors", async () => {
    const code = await app.invite("Sam");
    await expectUntransformedHtml(200, await app.get(`/join/${code}`, {}));
    await expectUntransformedHtml(404, await app.get("/join/AAAAAAAAAAAAAAAAAAAAAA", {}));

    await app.worker.sql("DROP TABLE links");
    await expectUntransformedHtml(500, await app.get(`/join/${code}`, {}));
  });
});

test("responses that aren't HTML keep plain no-store", async () => {
  const responses = [
    await app.redeem("AAAAAAAAAAAAAAAAAAAAAA"),
    await app.device("not-a-token", "DELETE", "/v1/device"),
    await app.get("/v1/link", {}),
  ];
  expect(responses.map((response) => response.headers.get("cache-control"))).toEqual(["no-store", "no-store", "no-store"]);
});
