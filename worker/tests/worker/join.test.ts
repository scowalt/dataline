import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import wrangler from "../../wrangler.jsonc";
import { type App, startApp } from "./support/client.ts";

const installer = "https://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip";

let app: App;
let released: App;
beforeAll(async () => {
  app = await startApp({ DOWNLOAD_URL: "" });
  released = await startApp({ DOWNLOAD_URL: installer });
}, 300_000);
afterAll(async () => {
  await app.stop();
  await released.stop();
});

const links = (html: string) => [...html.matchAll(/<a [^>]*href="([^"]*)"/g)].map((match) => match[1]!);
const steps = (html: string) => [...html.matchAll(/<li><span[^>]*>\d<\/span><div><h2>([^<]*)<\/h2>/g)].map((match) => match[1]!);
const threeSteps = ["Download dataline", "Open Install dataline", "Connect it to Scott"];

async function open(on: App) {
  const code = await on.invite("Sam");
  const response = await on.get(`/join/${code}`, {});
  expect(response.status).toBe(200);
  return { code, response, html: await response.text() };
}

describe("the setup page", () => {
  test("with DOWNLOAD_URL set, step 1 downloads the installer in the same tab", async () => {
    const { code, response, html } = await open(released);
    expect(steps(html)).toEqual(threeSteps);
    expect(links(html)).toEqual([installer, `dataline://link?code=${code}`]);
    expect(html).not.toContain("target=");
    expect(response.headers.get("referrer-policy")).toBe("same-origin");
  });

  test("with DOWNLOAD_URL empty, step 1 says dataline isn't ready", async () => {
    const { code, html } = await open(app);
    expect(steps(html)).toEqual(threeSteps);
    expect(links(html)).toEqual([`dataline://link?code=${code}`]);
    expect(html).toContain("dataline isn&#39;t ready to install yet.");
  });

  test("wrangler.jsonc holds no DOWNLOAD_URL but the release address", () => {
    expect(["", installer]).toContain(wrangler.vars.DOWNLOAD_URL);
  });

  test("loading it again and again leaves the code usable", async () => {
    const code = await app.invite("Sam");
    for (let i = 0; i < 5; i++) expect((await app.get(`/join/${code}`, {})).status).toBe(200);
    expect((await fetch(`${app.worker.url}/join/${code}`, { method: "HEAD" })).status).toBe(200);
    expect((await app.redeem(code)).status).toBe(200);
  });

  test("a trailing slash opens the same page", async () => {
    const code = await app.invite("Sam");
    const response = await app.get(`/join/${code}/`, {});
    expect(response.status).toBe(200);
    expect(links(await response.text())).toEqual([`dataline://link?code=${code}`]);
    expect((await app.redeem(code)).status).toBe(200);
  });

  test("a used, expired and unknown code get the same page", async () => {
    const used = await app.invite("Sam");
    await app.redeem(used);
    const expired = await app.invite("Sam");
    await app.worker.sql("UPDATE links SET expires_at = 1");

    const pages: [number, string][] = [];
    for (const code of [used, expired, "AAAAAAAAAAAAAAAAAAAAAA", "short"]) {
      const response = await app.get(`/join/${code}`, {});
      pages.push([response.status, (await response.text()).replace(/nonce="[^"]*"/g, "")]);
    }
    expect(pages[0]![0]).toBe(404);
    expect(pages[0]![1]).toContain("“Share call reports with Scott”");
    expect(pages[0]![1]).toContain("If it&#39;s off, sharing is paused.");
    expect(pages[0]![1]).toContain("If you don&#39;t see the switch, ask Scott for a new link.");
    for (const other of pages.slice(1)) expect(other).toEqual(pages[0]!);
  });

  test("without scripts, all three steps and the phone advice are there", async () => {
    const { html } = await open(released);
    const unscripted = html.replace(/<script[\s\S]*?<\/script>/g, "");
    expect(steps(unscripted)).toEqual(threeSteps);
    expect(unscripted).toContain('<p class="unscripted">On a phone or tablet? Open this page on your Mac instead.</p>');
    expect(unscripted).toContain('<div class="on-mac">');
    expect(unscripted.match(/<details class="stuck"><summary>Stuck on this step\?<\/summary>/g)).toHaveLength(3);
    expect(unscripted).not.toContain("<details open");
    expect(unscripted).toContain(".on-phone,.with-share,.js .unscripted,.phone .on-mac,.can-share .without-share{display:none}");
  });

  test("the policy allows the one script and the styles by nonce and nothing else", async () => {
    const { response, html } = await open(app);
    const nonce = html.match(/<script nonce="([^"]+)">/)![1]!;
    expect(response.headers.get("content-security-policy")).toBe(
      `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; img-src data:; form-action 'self'; base-uri 'none'; frame-ancestors 'none'`,
    );
    expect(html.match(/<script/g)).toHaveLength(1);
    expect(html.split("<style").length).toBe(html.split(`<style nonce="${nonce}">`).length);
    expect(html).not.toMatch(/ on[a-z]+="| style="/);
    expect([...html.matchAll(/ src="([^":]*:[^",]*)/g)].map((match) => match[1])).toEqual(["data:image/png;base64"]);

    for (const path of ["/join/AAAAAAAAAAAAAAAAAAAAAA", "/links", "/"]) {
      const other = await app.get(path);
      expect(other.headers.get("content-security-policy")).not.toContain("script-src");
      expect(await other.text()).not.toContain("<script");
    }
  });
});

describe("the page's script", () => {
  const mac = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/26.0 Safari/605.1.15";
  const iphone = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148";
  const macFirefox = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:164.0) Gecko/20100101 Firefox/164.0";
  const macChrome = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36";
  type Share = (data: unknown) => Promise<void>;

  async function run(userAgent: string, maxTouchPoints: number, share?: Share) {
    const { html } = await open(app);
    const code = html.match(/<script[^>]*>([\s\S]*?)<\/script>/)![1]!;
    const classes = new Set<string>();
    const focused: string[] = [];
    const listeners: ((event: unknown) => void)[] = [];
    const document = {
      documentElement: { classList: { add: (name: string) => classes.add(name), remove: (name: string) => classes.delete(name) } },
      addEventListener: (_: string, listener: (event: unknown) => void) => listeners.push(listener),
      querySelector: (selector: string) => ({ focus: () => focused.push(selector) }),
    };
    new Function("document", "navigator", code)(document, { userAgent, maxTouchPoints, share });
    const tap = async (selector: string, dataset: Record<string, string> = {}) => {
      const closest = (wanted: string) => (wanted === selector ? { dataset } : null);
      for (const listener of listeners) listener({ target: { closest } });
      await Bun.sleep(0);
    };
    return { classes, focused, tap };
  }

  test.each([
    ["a Mac", mac, 0, ["js"]],
    ["an iPhone", iphone, 5, ["js", "phone"]],
    ["an iPad that says it's a Mac", mac, 5, ["js", "phone"]],
    ["a Mac running Firefox that reports a touchscreen", macFirefox, 5, ["js"]],
    ["a Mac running Chrome that reports a touchscreen", macChrome, 16, ["js"]],
    ["an Android phone", "Mozilla/5.0 (Linux; Android 16) Mobile", 5, ["js", "phone"]],
  ])("tells %s apart", async (_, userAgent, touches, expected) => {
    expect([...(await run(userAgent, touches)).classes]).toEqual(expected);
  });

  test("shares the page's link, and shows it to copy if sharing fails", async () => {
    const shared: unknown[] = [];
    let failure = "AbortError";
    const { classes, tap } = await run(iphone, 5, (data) => {
      shared.push(data);
      return Promise.reject(Object.assign(new Error("no"), { name: failure }));
    });
    await tap("[data-share]", { share: "https://dataline.example/join/x" });
    expect(shared).toEqual([{ url: "https://dataline.example/join/x" }]);
    expect(classes.has("can-share")).toBe(true);
    failure = "NotAllowedError";
    await tap("[data-share]", { share: "https://dataline.example/join/x" });
    expect(classes.has("can-share")).toBe(false);
  });

  test("shows the steps to someone who is on their Mac after all", async () => {
    const { classes, focused, tap } = await run(iphone, 5);
    await tap("[data-steps]");
    expect([...classes]).toEqual(["js"]);
    expect(focused).toEqual([".on-mac h1"]);
  });
});

describe("a DOWNLOAD_URL that isn't the release address", () => {
  test("never becomes a link", async () => {
    const hostile = await startApp({ DOWNLOAD_URL: "https://github.com.evil.example/Install-dataline.zip" });
    try {
      const { code, html } = await open(hostile);
      expect(links(html)).toEqual([`dataline://link?code=${code}`]);
      expect(html).not.toContain("evil.example");
    } finally {
      await hostile.stop();
    }
  }, 180_000);
});
