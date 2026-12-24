const encode = (value: object | ArrayBuffer) =>
  Buffer.from(value instanceof ArrayBuffer ? new Uint8Array(value) : JSON.stringify(value)).toString("base64url");

const algorithm = { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" };

export async function accessSigner(issuer: string, audience: string) {
  const pair = await crypto.subtle.generateKey(algorithm, true, ["sign", "verify"]);
  const publicKey = { ...(await crypto.subtle.exportKey("jwk", pair.publicKey)), kid: "test-key" };
  const sign = async (claims: Record<string, unknown> = {}, header: Record<string, unknown> = {}) => {
    const now = Math.floor(Date.now() / 1000);
    const signed = `${encode({ alg: "RS256", kid: "test-key", ...header })}.${encode({ aud: [audience], iss: issuer, exp: now + 3600, ...claims })}`;
    const signature = await crypto.subtle.sign(algorithm.name, pair.privateKey, new TextEncoder().encode(signed));
    return `${signed}.${encode(signature)}`;
  };
  return { publicKey, sign };
}
