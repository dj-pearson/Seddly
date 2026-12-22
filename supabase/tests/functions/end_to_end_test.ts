/**
 * Runs the real handlers against the real migrations through a real PostgREST,
 * so a renamed column or SQL argument fails here. Only Supabase Auth and the
 * outside services are faked. Started by supabase/tests/run.sh.
 */
import { assertEquals } from "jsr:@std/assert@1.0.16";
import { jwtVerify, SignJWT } from "../../functions/_shared/deps.ts";
import { type Deps } from "../../functions/_shared/http.ts";
import {
  appleChain,
  appleTransaction,
  captureLogs,
  fixture,
  googleRoute,
  pem,
  playSubscription,
  reply,
  type Route,
} from "../../functions/_shared/testing.ts";
import { createHandler as api } from "../../functions/api-commitments/handler.ts";
import { createHandler as deleteAccount } from "../../functions/delete-account/handler.ts";
import { createHandler as extract } from "../../functions/extract-commitments/handler.ts";
import { createHandler as dispute } from "../../functions/generate-dispute-summary/handler.ts";
import { createHandler as silentPush } from "../../functions/send-silent-push/handler.ts";
import { createHandler as webhook } from "../../functions/subscription-webhook/handler.ts";
import { createHandler as verifyPurchase } from "../../functions/verify-purchase/handler.ts";

const REST = Deno.env.get("TEST_POSTGREST_URL")!;
const SECRET = new TextEncoder().encode(Deno.env.get("TEST_JWT_SECRET")!);
const token = (claims: Record<string, unknown>) =>
  new SignJWT(claims).setProtectedHeader({ alg: "HS256" }).setExpirationTime("1h").sign(SECRET);
const serviceKey = await token({ role: "service_role" });
const now = new Date();
const chain = await appleChain();
const apns = await pem("ES256");

function deps(...routes: Route[]): Deps {
  const env: Record<string, string> = {
    SUPABASE_URL: "http://supabase.test",
    SUPABASE_SERVICE_ROLE_KEY: serviceKey,
    ANTHROPIC_API_KEY: "sk-test",
    CRON_SECRET: "cron",
    APNS_PRIVATE_KEY: apns.pem,
    APNS_KEY_ID: "K",
    APNS_TEAM_ID: "T",
    GOOGLE_PLAY_SERVICE_ACCOUNT_JSON: JSON.stringify({ client_email: "a@b", private_key: rsa.pem }),
    EXTRACT_DAILY_LIMIT: "3",
  };
  return {
    env: (name) => env[name],
    now: () => now,
    fetch: async (input, init) => {
      const request = new Request(input, init);
      const url = new URL(request.url);
      const call = { method: request.method, headers: request.headers, body: await request.text() };
      for (const route of routes) {
        const response = await route(url, call);
        if (response) return response;
      }
      if (url.pathname.startsWith("/rest/v1/")) {
        return fetch(REST + url.pathname.slice("/rest/v1".length) + url.search, {
          method: call.method,
          headers: call.headers,
          body: call.body || undefined,
        });
      }
      if (url.pathname === "/auth/v1/user") {
        try {
          const jwt = call.headers.get("Authorization")!.slice("Bearer ".length);
          const { payload } = await jwtVerify(jwt, SECRET);
          if (payload.sub) return reply({ id: payload.sub, app_metadata: {} });
        } catch { /* fall through */ }
        return reply({ error_code: "bad_jwt", msg: "invalid" }, 403);
      }
      throw new Error(`unexpected request ${request.url}`);
    },
  };
}
const rsa = await pem("RS256");

/** A signed-in device: its own requests to PostgREST and to the functions. */
async function signUp() {
  const id = crypto.randomUUID();
  const created = await rest(serviceKey, "POST", "rpc/test_sign_up", { p_id: id });
  assertEquals(created.status, 204);
  const jwt = await token({ sub: id, role: "authenticated" });
  return { id, jwt };
}

async function rest(jwt: string, method: string, path: string, body?: unknown, prefer = "") {
  const response = await fetch(`${REST}/${path}`, {
    method,
    headers: { Authorization: `Bearer ${jwt}`, "Content-Type": "application/json", Prefer: prefer },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  return { status: response.status, body: text ? JSON.parse(text) : undefined };
}

async function send(
  handler: (req: Request) => Promise<Response>,
  jwt: string,
  body?: unknown,
  method = "POST",
  query = "",
  headers: Record<string, string> = {},
) {
  let response!: Response;
  let logs = "";
  logs = await captureLogs(async () => {
    response = await handler(
      new Request(`http://f.test/${query}`, {
        method,
        headers: { Authorization: `Bearer ${jwt}`, ...headers },
        body: body === undefined ? undefined : JSON.stringify(body),
      }),
    );
  });
  const result = await response.json();
  if (response.status === 500) throw new Error(logs);
  return { status: response.status, body: result };
}

let purchases = 0;
async function buy(jwt: string, product = "proplus", overrides: Record<string, unknown> = {}) {
  const transaction = appleTransaction({
    originalTransactionId: `e2e-${++purchases}`,
    productId: `com.pearsonmedia.Seddly.${product}.monthly`,
    ...overrides,
  }, now);
  const signed_transaction = await chain.sign(transaction);
  const result = await send(verifyPurchase(deps(), chain), jwt, { platform: "apple", signed_transaction });
  return { ...result, transaction, signed_transaction };
}

const claude = (text: string): Route => (url) =>
  url.hostname === "api.anthropic.com"
    ? reply({ stop_reason: "end_turn", content: [{ type: "text", text }], usage: {} })
    : undefined;

Deno.test("buy, extract, hit the quota, get refunded, lose access", async () => {
  const contract = await fixture("extract-commitments");
  const user = await signUp();
  const run = () => send(extract(deps(claude(JSON.stringify(contract.response)))), user.jwt, contract.request);

  assertEquals((await run()).status, 403);
  const { status, body, transaction } = await buy(user.jwt, "pro");
  assertEquals([status, body.tier, body.status], [200, "pro", "active"]);
  assertEquals(body.expires_at, new Date(transaction.expiresDate).toISOString());

  assertEquals(await run(), { status: 200, body: contract.response });
  assertEquals([(await run()).status, (await run()).status, (await run()).status], [200, 200, 429]);
  const audit = await rest(user.jwt, "GET", "privacy_audit_log?select=event_type,text_length_sent");
  assertEquals(
    audit.body,
    Array(3).fill({ event_type: "ai_extraction", text_length_sent: contract.request.text.length }),
  );

  const input = await fixture("generate-dispute-summary");
  assertEquals((await send(dispute(deps()), user.jwt, input.request)).status, 403);

  const signedPayload = await chain.sign({
    notificationType: "REFUND",
    notificationUUID: crypto.randomUUID(),
    signedDate: now.getTime() + 1000,
    data: {
      bundleId: transaction.bundleId,
      environment: "Production",
      signedTransactionInfo: await chain.sign({ ...transaction, revocationDate: now.getTime() }),
    },
  });
  assertEquals((await send(webhook(deps(), chain), "", { signedPayload })).body, { ok: true });
  assertEquals(await run(), { status: 403, body: { error: "subscription_required" } });
});

Deno.test("a purchase follows its owner to a new identity", async () => {
  const [anonymous, signedIn] = [await signUp(), await signUp()];
  const { signed_transaction } = await buy(anonymous.jwt);
  const moved = await send(verifyPurchase(deps(), chain), signedIn.jwt, { platform: "apple", signed_transaction });
  assertEquals(moved.body.tier, "pro_plus");
  const summary = await fixture("generate-dispute-summary");
  const run = (jwt: string) => send(dispute(deps(claude(summary.response.summary))), jwt, summary.request);
  assertEquals((await run(anonymous.jwt)).status, 403);
  assertEquals(await run(signedIn.jwt), { status: 200, body: summary.response });
});

Deno.test("google purchase", async () => {
  const user = await signUp();
  const { requests } = await fixture("verify-purchase");
  const handler = verifyPurchase(deps(googleRoute(() => reply(playSubscription({}, now)))));
  const { status, body } = await send(handler, user.jwt, requests.google);
  assertEquals([status, body.tier, body.status], [200, "pro_plus", "active"]);
});

for (const table of ["commitments", "entities"]) {
  Deno.test(`the ${table} sync fixture round-trips through PostgREST`, async () => {
    const contract = await fixture(`sync-${table}`);
    const user = await signUp();
    const push = () =>
      rest(
        user.jwt,
        "POST",
        `${table}?on_conflict=id`,
        contract.push_request,
        "resolution=merge-duplicates,return=representation",
      );
    assertEquals((await push()).status, 403, "sync needs Pro+");
    await buy(user.jwt);

    const pushed = await push();
    assertEquals(pushed.status, 201);
    const comparable = (rows: Record<string, unknown>[]) =>
      rows.map((row) => ({ ...row, user_id: "", updated_at: "" })).sort((a, b) => `${row(a)}`.localeCompare(row(b)));
    const row = (value: Record<string, unknown>) => String(value.id);
    assertEquals(comparable(pushed.body), comparable(contract.response));

    const pulled = await rest(
      user.jwt,
      "GET",
      `${table}?updated_at=gt.2000-01-01T00:00:00Z&order=updated_at,id&limit=500`,
    );
    assertEquals(comparable(pulled.body), comparable(contract.response));

    const stranger = await signUp();
    assertEquals((await rest(stranger.jwt, "GET", table)).body, []);
    // Clean up, so the fixture ids are free for the next run.
    await send(deleteAccount(deps()), user.jwt, undefined, "DELETE");
  });
}

Deno.test("a deleted row stays deleted when another device pushes it", async () => {
  const user = await signUp();
  await buy(user.jwt);
  const row = { id: crypto.randomUUID(), entity_name: "Acme", summary: "Pay", full_text: "Pay", deleted_at: null };
  const push = (value: unknown) =>
    rest(user.jwt, "POST", "commitments?on_conflict=id", [value], "resolution=merge-duplicates,return=representation");
  await push(row);
  const tombstone = await push({ ...row, deleted_at: now.toISOString() });
  assertEquals(tombstone.status, 200);
  const stale = await push({ ...row, summary: "Edited offline" });
  assertEquals([stale.status, stale.body[0].summary, stale.body[0].deleted_at !== null], [200, "Pay", true]);
});

Deno.test("REST API: create, list, update, delete", async () => {
  const user = await signUp();
  await buy(user.jwt);
  const call = (method: string, query = "", body?: unknown) => send(api(deps()), user.jwt, body, method, query);
  const created = await call("POST", "", {
    entity_name: "50% off_Co",
    summary: "Pay",
    confidence: 0,
    dollar_amount: 0,
  });
  assertEquals([created.status, created.body.confidence, created.body.dollar_amount], [201, 0, 0]);
  await call("POST", "", { entity_name: "Other", summary: "Pay" });
  assertEquals((await call("GET", "?limit=1")).body.pagination, { limit: 1, offset: 0, total: 2 });
  assertEquals((await call("GET", "?offset=50")).body.data, []);
  const found = await call("GET", `?entity=${encodeURIComponent("50% OFF_")}`);
  assertEquals(found.body.data.map((r: { id: string }) => r.id), [created.body.id]);
  assertEquals((await call("PATCH", "", { id: created.body.id, status: "fulfilled" })).body.status, "fulfilled");
  assertEquals((await call("DELETE", `?id=${created.body.id}`)).body, { deleted: true });
  assertEquals((await call("GET", `?id=${created.body.id}`)).status, 404);
  assertEquals((await call("DELETE", `?id=${created.body.id}`)).status, 404);
  const pulled = await rest(user.jwt, "GET", `commitments?id=eq.${created.body.id}`);
  assertEquals(pulled.body[0].deleted_at !== null, true, "the deletion reaches other devices");
});

Deno.test("device token: register, push, prune", async () => {
  const user = await signUp();
  await buy(user.jwt, "pro");
  const { request } = await fixture("register-device-token");
  assertEquals((await rest(user.jwt, "POST", "rpc/register_device_token", request)).status, 204);
  const push = (status: number) =>
    send(
      silentPush(deps((url) =>
        url.pathname.endsWith(request.p_token)
          ? reply(status === 410 ? { reason: "Unregistered", timestamp: Date.now() + 1000 } : undefined, status)
          : url.hostname.endsWith("push.apple.com")
          ? reply(undefined)
          : undefined
      )),
      "",
      {},
      "POST",
      "",
      { "X-Cron-Secret": "cron" },
    );
  const before = (await push(200)).body.sent;
  assertEquals((await push(410)).body.pruned, 1);
  assertEquals((await push(200)).body.sent, before - 1);
});

Deno.test("delete account: gone everywhere, and the token stops working", async () => {
  const user = await signUp();
  const { signed_transaction } = await buy(user.jwt);
  await rest(user.jwt, "POST", "commitments", { entity_name: "Acme", summary: "x", full_text: "x" });
  assertEquals((await send(deleteAccount(deps()), user.jwt, undefined, "DELETE")).body, { deleted: true });
  for (const table of ["users", "commitments", "privacy_audit_log"]) {
    assertEquals((await rest(user.jwt, "GET", table)).body, [], table);
  }
  assertEquals(
    (await rest(user.jwt, "POST", "commitments", { entity_name: "x", summary: "x", full_text: "x" })).status,
    403,
  );
  // The purchase is free to be restored on a new account.
  const again = await signUp();
  const restored = await send(verifyPurchase(deps(), chain), again.jwt, { platform: "apple", signed_transaction });
  assertEquals(restored.body.tier, "pro_plus");
});
