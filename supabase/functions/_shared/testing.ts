import { type Deps } from "./http.ts";
import * as x509 from "npm:@peculiar/x509@1.14.3";

/** Matches a request, or returns undefined to let the next route try. */
export type Route = (url: URL, init: { method: string; body: string; headers: Headers }) =>
  | Response
  | undefined
  | Promise<Response | undefined>;

export interface Call {
  method: string;
  url: string;
  body: string;
  headers: Headers;
}

export const NOW = new Date("2026-12-22T12:00:00Z");
export const USER_ID = "5e0f8a3c-6d21-4a77-8b1e-2f9c4d7e1a60";

/** Dependencies with every request answered by a route. An unexpected request fails the test. */
export function testDeps(env: Record<string, string>, routes: Route[], now = NOW): Deps & { calls: Call[] } {
  const calls: Call[] = [];
  const all: Record<string, string> = {
    SUPABASE_URL: "http://supabase.test",
    SUPABASE_SERVICE_ROLE_KEY: "service-key",
    ...env,
  };
  return {
    calls,
    env: (name) => all[name],
    now: () => now,
    fetch: async (input, init) => {
      const request = new Request(input, init);
      const call = { method: request.method, url: request.url, headers: request.headers, body: await request.text() };
      calls.push(call);
      for (const route of routes) {
        const response = await route(new URL(call.url), call);
        if (response) return response;
      }
      throw new Error(`unexpected request: ${call.method} ${call.url}`);
    },
  };
}

export const reply = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(body === undefined ? null : JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", ...headers },
  });

/** Supabase Auth: "Bearer good" is the test user, everything else is rejected. */
export const authRoute = (providers: string[] = []): Route => (url, { headers }) => {
  if (url.pathname !== "/auth/v1/user") return;
  return headers.get("Authorization") === "Bearer good"
    ? reply({ id: USER_ID, app_metadata: { providers } })
    : reply({ code: 403, error_code: "bad_jwt", msg: "invalid JWT" }, 403);
};

/** Database functions. A value is the result; a function gets the arguments. */
export const rpcRoute = (results: Record<string, unknown>): Route => (url, { body }) => {
  const name = /^\/rest\/v1\/rpc\/(\w+)$/.exec(url.pathname)?.[1];
  if (!name || !Object.hasOwn(results, name)) return;
  const result = results[name];
  const value = typeof result === "function" ? result(JSON.parse(body)) : result;
  return value instanceof Response ? value : reply(value);
};

export const auditRoute: Route = (url, { method }) =>
  url.pathname === "/rest/v1/privacy_audit_log" && method === "POST" ? reply(undefined, 201) : undefined;

export const LIMIT_OK = [{ allowed: true, retry_after_seconds: 0 }];

export function post(body: unknown, headers: Record<string, string> = { Authorization: "Bearer good" }): Request {
  return new Request("http://functions.test/", {
    method: "POST",
    headers: { "Content-Type": "application/json", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

export async function fixture(name: string) {
  return JSON.parse(await Deno.readTextFile(new URL(`./fixtures/${name}.json`, import.meta.url)));
}

/** Runs `body` with logs captured, so tests can read them and output stays clean. */
export async function captureLogs(body: () => Promise<void>): Promise<string> {
  const lines: string[] = [];
  const original = { info: console.info, warn: console.warn, error: console.error };
  console.info = console.warn = console.error = (line) => void lines.push(String(line));
  try {
    await body();
  } finally {
    Object.assign(console, original);
  }
  return lines.join("\n");
}

export async function pem(algorithm: "ES256" | "RS256"): Promise<{ pem: string; publicKey: CryptoKey }> {
  const pair = await crypto.subtle.generateKey(
    algorithm === "ES256" ? { name: "ECDSA", namedCurve: "P-256" } : {
      name: "RSASSA-PKCS1-v1_5",
      hash: "SHA-256",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
    },
    true,
    ["sign", "verify"],
  ) as CryptoKeyPair;
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const lines = btoa(String.fromCharCode(...der)).match(/.{1,64}/g)!.join("\n");
  return { pem: `-----BEGIN PRIVATE KEY-----\n${lines}\n-----END PRIVATE KEY-----\n`, publicKey: pair.publicKey };
}

export interface ChainOptions {
  leafOid?: string | null;
  intermediateOid?: string | null;
  intermediateIsCa?: boolean;
  leafIsCa?: boolean;
  notAfter?: Date;
}

/** A certificate chain shaped like Apple's, and a function that signs JWS with it. */
export async function appleChain(options: ChainOptions = {}) {
  const ec = (namedCurve: string) =>
    crypto.subtle.generateKey({ name: "ECDSA", namedCurve }, true, ["sign", "verify"]) as Promise<CryptoKeyPair>;
  const [rootKeys, intermediateKeys, leafKeys] = await Promise.all([ec("P-384"), ec("P-384"), ec("P-256")]);
  const marker = (oid: string) => new x509.Extension(oid, false, new Uint8Array([5, 0]));
  const notBefore = new Date("2024-01-01T00:00:00Z");
  const notAfter = options.notAfter ?? new Date("2039-01-01T00:00:00Z");
  const hash = "SHA-384";

  const root = await x509.X509CertificateGenerator.createSelfSigned({
    serialNumber: "01",
    name: "CN=Test Root",
    keys: rootKeys,
    notBefore,
    notAfter: new Date("2040-01-01T00:00:00Z"),
    signingAlgorithm: { name: "ECDSA", hash },
    extensions: [new x509.BasicConstraintsExtension(true, undefined, true)],
  });
  const { leafOid = "1.2.840.113635.100.6.11.1", intermediateOid = "1.2.840.113635.100.6.2.1" } = options;
  const intermediate = await x509.X509CertificateGenerator.create({
    serialNumber: "02",
    subject: "CN=Test WWDR",
    issuer: root.subject,
    publicKey: intermediateKeys.publicKey,
    signingKey: rootKeys.privateKey,
    notBefore,
    notAfter,
    signingAlgorithm: { name: "ECDSA", hash },
    extensions: [
      new x509.BasicConstraintsExtension(options.intermediateIsCa ?? true, undefined, true),
      ...(intermediateOid ? [marker(intermediateOid)] : []),
    ],
  });
  const leaf = await x509.X509CertificateGenerator.create({
    serialNumber: "03",
    subject: "CN=Test Receipt Signing",
    issuer: intermediate.subject,
    publicKey: leafKeys.publicKey,
    signingKey: intermediateKeys.privateKey,
    notBefore,
    notAfter,
    signingAlgorithm: { name: "ECDSA", hash },
    extensions: [
      new x509.BasicConstraintsExtension(options.leafIsCa ?? false, undefined, true),
      ...(leafOid ? [marker(leafOid)] : []),
    ],
  });

  const x5c = [leaf, intermediate, root].map((cert) => cert.toString("base64"));
  const encode = (value: Uint8Array | string) =>
    btoa(String.fromCharCode(...(typeof value === "string" ? new TextEncoder().encode(value) : value)))
      .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  const sign = async (payload: unknown, header: Record<string, unknown> = {}) => {
    const input = `${encode(JSON.stringify({ alg: "ES256", x5c, ...header }))}.${encode(JSON.stringify(payload))}`;
    const signature = await crypto.subtle.sign(
      { name: "ECDSA", hash: "SHA-256" },
      leafKeys.privateKey,
      new TextEncoder().encode(input),
    );
    return `${input}.${encode(new Uint8Array(signature))}`;
  };
  return { appleRoot: new Uint8Array(root.rawData), x5c, sign };
}

const DAY = 86_400_000;

/** A StoreKit 2 transaction payload with Apple's field names. */
export function appleTransaction(overrides: Record<string, unknown> = {}, now = NOW) {
  return {
    transactionId: "2000000000000002",
    originalTransactionId: "2000000000000001",
    bundleId: "com.pearsonmedia.Seddly",
    productId: "com.pearsonmedia.Seddly.proplus.monthly",
    purchaseDate: now.getTime() - DAY,
    expiresDate: now.getTime() + 31 * DAY,
    signedDate: now.getTime(),
    type: "Auto-Renewable Subscription",
    environment: "Production",
    ...overrides,
  };
}

/** A purchases.subscriptionsv2 resource. */
export function playSubscription(overrides: Record<string, unknown> = {}, now = NOW) {
  return {
    kind: "androidpublisher#subscriptionPurchaseV2",
    startTime: new Date(now.getTime() - DAY).toISOString(),
    subscriptionState: "SUBSCRIPTION_STATE_ACTIVE",
    acknowledgementState: "ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED",
    lineItems: [{
      productId: "com.pearsonmedia.seddly.proplus.monthly",
      expiryTime: new Date(now.getTime() + 31 * DAY).toISOString(),
    }],
    ...overrides,
  };
}

/** Google's token and Play Developer API endpoints. */
export const googleRoute = (subscription: () => Response, acknowledgements: string[] = []): Route => (url) => {
  if (url.href === "https://oauth2.googleapis.com/token") return reply({ access_token: "google-token" });
  if (url.hostname !== "androidpublisher.googleapis.com") return;
  if (url.pathname.endsWith(":acknowledge")) {
    acknowledgements.push(url.pathname);
    return reply({});
  }
  return subscription();
};
