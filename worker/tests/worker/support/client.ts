import { accessSigner } from "./access.ts";
import { startSink } from "./sink.ts";
import { freePort, startWorker } from "./worker.ts";

export const audience = "test-audience";
export const alertsToken = "test-alerts-token";

export async function startApp(vars: Record<string, string> = {}, port = freePort()) {
  const sink = startSink();
  const signer = await accessSigner(sink.url, audience);
  sink.keys.push(signer.publicKey);
  const worker = await startWorker(
    {
      ACCESS_ISSUER: sink.url,
      ACCESS_AUD: audience,
      ALERTS_URL: sink.url,
      ALERTS_TOKEN: alertsToken,
      ERROR_TRACKING_HOST: sink.url,
      ERROR_TRACKING_KEY: "phc_test_project_key",
      ...vars,
    },
    port,
  );
  const owner = await signer.sign();
  const ownerHeaders = { "cf-access-jwt-assertion": owner };

  const get = (path: string, headers: Record<string, string> = ownerHeaders) => fetch(`${worker.url}${path}`, { headers, redirect: "manual" });

  const form = (path: string, fields: Record<string, string>, headers: Record<string, string> = {}) =>
    fetch(`${worker.url}${path}`, {
      method: "POST",
      headers: { ...ownerHeaders, origin: worker.url, "content-type": "application/x-www-form-urlencoded", ...headers },
      body: new URLSearchParams(fields).toString(),
      redirect: "manual",
    });

  const invite = async (name: string) => {
    const response = await form("/links", { name });
    const code = (await response.text()).match(/\/join\/([A-Za-z0-9_-]+)/)?.[1];
    if (!code) throw new Error(`no join link in the ${response.status} response`);
    return code;
  };

  const redeem = (code: string) => fetch(`${worker.url}/v1/link`, { method: "POST", body: JSON.stringify({ code }) });

  const link = async (name: string) => {
    const response = await redeem(await invite(name));
    const { token } = (await response.json()) as { token: string };
    const [row] = await worker.rows("SELECT id FROM devices ORDER BY linked_at DESC, rowid DESC LIMIT 1");
    return { token, id: String(row!.id) };
  };

  const device = (token: string, method: string, path: string, body?: string | ReadableStream) =>
    fetch(`${worker.url}${path}`, { method, headers: { authorization: `Bearer ${token}` }, body });

  const put = (token: string, id: string, body: unknown) =>
    device(token, "PUT", `/v1/calls/${id}`, typeof body === "string" ? body : JSON.stringify(body));

  const stop = async () => {
    await worker.stop();
    sink.stop();
  };

  return { sink, signer, worker, owner, get, form, invite, redeem, link, device, put, stop };
}

export type App = Awaited<ReturnType<typeof startApp>>;
