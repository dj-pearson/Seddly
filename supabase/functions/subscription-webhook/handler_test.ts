import { assertEquals } from "jsr:@std/assert@1.0.16";
import { createHandler, EFFECTS } from "./handler.ts";
import { appleChain, appleTransaction, captureLogs, NOW, post, reply, rpcRoute, testDeps } from "../_shared/testing.ts";

const chain = await appleChain();
const base = { bundleId: "com.pearsonmedia.Seddly", environment: "Production" };
const GRACE_UNTIL = NOW.getTime() + 6 * 86_400_000;

async function send(
  notificationType: string,
  options: {
    subtype?: string;
    transaction?: Record<string, unknown> | null;
    renewal?: Record<string, unknown>;
    data?: Record<string, unknown>;
    env?: Record<string, string>;
    outcome?: unknown;
  } = {},
) {
  const data: Record<string, unknown> = { ...base, ...options.data };
  if (options.transaction !== null) {
    data.signedTransactionInfo = await chain.sign(appleTransaction(options.transaction));
  }
  if (options.renewal) data.signedRenewalInfo = await chain.sign({ signedDate: NOW.getTime(), ...options.renewal });
  const signedPayload = await chain.sign({
    notificationType,
    subtype: options.subtype,
    notificationUUID: "11111111-2222-4333-8444-555555555555",
    version: "2.0",
    signedDate: NOW.getTime() - 1000,
    data,
  });
  // deno-lint-ignore no-explicit-any
  const events: any[] = [];
  const deps = testDeps(options.env ?? {}, [
    rpcRoute({
      process_subscription_event: (args: unknown) => {
        events.push(args);
        return options.outcome ?? "applied";
      },
    }),
  ]);
  let response!: Response;
  const logs = await captureLogs(async () => {
    response = await createHandler(deps, chain)(post({ signedPayload }, {}));
  });
  return { status: response.status, body: await response.json(), events, logs };
}

Deno.test("a renewal becomes one event with its id, signing time and state", async () => {
  const { status, body, events } = await send("DID_RENEW", { subtype: "BILLING_RECOVERY" });
  assertEquals([status, body], [200, { ok: true }]);
  assertEquals(events, [{
    p_platform: "apple",
    p_event_id: "11111111-2222-4333-8444-555555555555",
    p_event_type: "DID_RENEW.BILLING_RECOVERY",
    p_purchase_key: "2000000000000001",
    p_signed_at: "2026-12-22T11:59:59.000Z",
    p_replaces_key: null,
    p_owner_hint: null,
    p_state: {
      product_id: "com.pearsonmedia.Seddly.proplus.monthly",
      tier: "pro_plus",
      status: "active",
      expires_at: "2027-01-22T12:00:00.000Z",
      environment: "production",
      period_start: "2026-12-21T12:00:00.000Z",
    },
  }]);
});

const expected = { sync: "active", expired: "expired", revoked: "revoked" };
for (const [type, effect] of Object.entries(EFFECTS)) {
  Deno.test(`${type} sets ${expected[effect]}`, async () => {
    assertEquals((await send(type)).events[0].p_state.status, expected[effect]);
  });
}

Deno.test("a failed renewal keeps access only for Apple's grace period", async () => {
  const lapsed = { expiresDate: NOW.getTime() - 1000 };
  const grace = await send("DID_FAIL_TO_RENEW", {
    subtype: "GRACE_PERIOD",
    transaction: lapsed,
    renewal: { gracePeriodExpiresDate: GRACE_UNTIL },
  });
  assertEquals(grace.events[0].p_state.status, "grace_period");
  assertEquals(grace.events[0].p_state.expires_at, new Date(GRACE_UNTIL).toISOString());
  // Without one the state keeps its past expiry, which grants nothing.
  const retry = await send("DID_FAIL_TO_RENEW", { transaction: lapsed, renewal: {} });
  assertEquals(retry.events[0].p_state.expires_at, "2026-12-22T11:59:59.000Z");
});

for (
  const type of ["DID_CHANGE_RENEWAL_STATUS", "CONSUMPTION_REQUEST", "PRICE_INCREASE", "SOMETHING_NEW", "toString"]
) {
  Deno.test(`${type} changes nothing`, async () => {
    const { status, events } = await send(type);
    assertEquals([status, events.length], [200, 0]);
  });
}

Deno.test("a Family Sharing notification is marked as such", async () => {
  const { events } = await send("DID_RENEW", { transaction: { inAppOwnershipType: "FAMILY_SHARED" } });
  assertEquals([events[0].p_purchase_key, events[0].p_state.family_shared], ["2000000000000001", true]);
  const own = await send("DID_RENEW", { transaction: { inAppOwnershipType: "PURCHASED" } });
  assertEquals("family_shared" in own.events[0].p_state, false);
});

Deno.test("TEST succeeds without a transaction", async () => {
  const { status, events } = await send("TEST", { transaction: null });
  assertEquals([status, events.length], [200, 0]);
});

Deno.test("another app and sandbox are refused, on the notification and on the transaction", async () => {
  assertEquals((await send("DID_RENEW", { data: { bundleId: "com.example.other" } })).status, 400);
  assertEquals((await send("DID_RENEW", { data: { bundleId: undefined } })).status, 400);
  assertEquals((await send("DID_RENEW", { transaction: { bundleId: "com.example.other" } })).status, 400);
  assertEquals((await send("DID_RENEW", { data: { environment: "Sandbox" } })).status, 400);
  assertEquals((await send("DID_RENEW", { transaction: { environment: "Sandbox" } })).status, 400);
  const allowed = await send("DID_RENEW", {
    data: { environment: "Sandbox" },
    transaction: { environment: "Sandbox" },
    env: { APPLE_ALLOWED_ENVIRONMENTS: "Sandbox" },
  });
  assertEquals(allowed.events[0].p_state.environment, "sandbox");
});

Deno.test("an unknown purchase is stored and logged, not lost", async () => {
  const { status, logs } = await send("SUBSCRIBED", { outcome: "unmatched" });
  assertEquals([status, logs.includes("unmatched")], [200, true]);
});

Deno.test("a database failure is a 500, so Apple retries", async () => {
  const { status, body } = await send("DID_RENEW", { outcome: reply({ code: "XX000", message: "down" }, 500) });
  assertEquals([status, body], [500, { error: "internal" }]);
});

Deno.test("unsigned and forged notifications are refused", async () => {
  const forger = await appleChain();
  const forged = await forger.sign({
    notificationType: "SUBSCRIBED",
    notificationUUID: "x",
    signedDate: NOW.getTime(),
  });
  await captureLogs(async () => {
    const handler = createHandler(testDeps({}, []), chain);
    assertEquals((await handler(post({ signedPayload: forged }, {}))).status, 401);
    assertEquals((await handler(post({ signedPayload: "a.b.c" }, {}))).status, 401);
    assertEquals((await handler(post({}, {}))).status, 400);
  });
});
