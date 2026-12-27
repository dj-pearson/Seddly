import { assertEquals } from "jsr:@std/assert@1.0.16";
import { createHandler } from "./handler.ts";
import {
  appleChain,
  appleTransaction,
  authRoute,
  captureLogs,
  fixture,
  googleRoute,
  LIMIT_OK,
  pem,
  playSubscription,
  post,
  reply,
  rpcRoute,
  testDeps,
  USER_ID,
} from "../_shared/testing.ts";

const chain = await appleChain();
const contract = await fixture("verify-purchase");
const serviceAccount = JSON.stringify({ client_email: "play@test.iam", private_key: (await pem("RS256")).pem });

async function call(
  body: unknown,
  options: { env?: Record<string, string>; play?: Record<string, unknown> | Response; answer?: unknown } = {},
) {
  // deno-lint-ignore no-explicit-any
  const recorded: any[] = [];
  const acknowledged: string[] = [];
  const deps = testDeps({ GOOGLE_PLAY_SERVICE_ACCOUNT_JSON: serviceAccount, ...options.env }, [
    authRoute(),
    rpcRoute({
      consume_rate_limit: LIMIT_OK,
      get_entitlement: [contract.responses.none],
      record_purchase: (args: unknown) => {
        recorded.push(args);
        return [options.answer ?? contract.responses.active];
      },
    }),
    googleRoute(
      () => options.play instanceof Response ? options.play : reply(playSubscription(options.play)),
      acknowledged,
    ),
  ]);
  let response!: Response;
  const logs = await captureLogs(async () => {
    response = await createHandler(deps, chain)(post(body));
  });
  return { status: response.status, body: await response.json(), recorded, acknowledged, logs, calls: deps.calls };
}

const apple = async (overrides: Record<string, unknown> = {}) => ({
  ...contract.requests.apple,
  signed_transaction: await chain.sign(appleTransaction(overrides)),
});

Deno.test("apple: records the verified transaction for the caller", async () => {
  const result = await call(await apple());
  assertEquals([result.status, result.body], [200, contract.responses.active]);
  assertEquals(result.recorded, [{
    p_user_id: USER_ID,
    p_platform: "apple",
    p_purchase_key: "2000000000000001",
    p_signed_at: "2026-12-22T12:00:00.000Z",
    p_replaces_key: null,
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

Deno.test("every contract response passes through unchanged", async () => {
  for (const answer of Object.values(contract.responses)) {
    assertEquals((await call(await apple(), { answer })).body, answer);
  }
});

Deno.test("apple: a Family Sharing transaction is marked, the purchaser's own is not", async () => {
  const shared = (await call(await apple({ inAppOwnershipType: "FAMILY_SHARED" }))).recorded[0];
  assertEquals([shared.p_purchase_key, shared.p_state.family_shared], ["2000000000000001", true]);
  for (const own of [{ inAppOwnershipType: "PURCHASED" }, {}]) {
    assertEquals("family_shared" in (await call(await apple(own))).recorded[0].p_state, false);
  }
});

Deno.test("apple: a refunded or upgraded transaction is not active", async () => {
  assertEquals((await call(await apple({ revocationDate: 1 }))).recorded[0].p_state.status, "revoked");
  assertEquals((await call(await apple({ isUpgraded: true }))).recorded[0].p_state.status, "expired");
});

const rejections: [string, Record<string, unknown>][] = [
  ["another app", { bundleId: "com.example.other" }],
  ["a missing bundle id", { bundleId: undefined }],
  ["a sandbox purchase", { environment: "Sandbox" }],
  ["an Xcode purchase", { environment: "Xcode" }],
  ["an unknown product", { productId: "com.pearsonmedia.Seddly.professional" }],
  ["a purchase without expiry", { expiresDate: undefined }],
];
for (const [name, overrides] of rejections) {
  Deno.test(`apple: rejects ${name}`, async () => {
    const result = await call(await apple(overrides));
    assertEquals([result.status, result.body.error, result.recorded.length], [400, "invalid_request", 0]);
  });
}

Deno.test("apple: rejects a transaction Apple did not sign", async () => {
  const forger = await appleChain();
  const result = await call({ platform: "apple", signed_transaction: await forger.sign(appleTransaction()) });
  assertEquals([result.status, result.recorded.length], [400, 0]);
});

Deno.test("apple: sandbox works once it is allowed", async () => {
  const env = { APPLE_ALLOWED_ENVIRONMENTS: "Production, Sandbox" };
  assertEquals(
    (await call(await apple({ environment: "Sandbox" }), { env })).recorded[0].p_state.environment,
    "sandbox",
  );
  assertEquals((await call(await apple({ environment: "Xcode" }), { env })).status, 400);
});

Deno.test("google: asks Google, records the answer and acknowledges it", async () => {
  const result = await call(contract.requests.google, {
    play: { acknowledgementState: "ACKNOWLEDGEMENT_STATE_PENDING", linkedPurchaseToken: "old-token" },
  });
  assertEquals([result.status, result.body], [200, contract.responses.active]);
  const [args] = result.recorded;
  assertEquals([args.p_platform, args.p_purchase_key, args.p_replaces_key], [
    "google",
    "play-token-0123456789",
    "old-token",
  ]);
  assertEquals([args.p_state.tier, args.p_state.status], ["pro_plus", "active"]);
  assertEquals(result.acknowledged, [
    "/androidpublisher/v3/applications/com.pearsonmedia.seddly/purchases/subscriptions/com.pearsonmedia.seddly.proplus.monthly/tokens/play-token-0123456789:acknowledge",
  ]);
});

Deno.test("google: an acknowledged purchase is not acknowledged again", async () => {
  assertEquals((await call(contract.requests.google)).acknowledged, []);
});

const states: [string, string][] = [
  ["CANCELED", "active"],
  ["IN_GRACE_PERIOD", "grace_period"],
  ["ON_HOLD", "expired"],
  ["PAUSED", "expired"],
  ["EXPIRED", "expired"],
  ["PENDING", "pending"],
];
for (const [state, status] of states) {
  Deno.test(`google: ${state} becomes ${status}`, async () => {
    const { recorded, acknowledged } = await call(contract.requests.google, {
      play: { subscriptionState: `SUBSCRIPTION_STATE_${state}`, acknowledgementState: "ACKNOWLEDGEMENT_STATE_PENDING" },
    });
    assertEquals(recorded[0].p_state.status, status);
    assertEquals(acknowledged.length, status === "active" || status === "grace_period" ? 1 : 0);
  });
}

Deno.test("google: unknown tokens, products and test purchases are rejected", async () => {
  assertEquals((await call(contract.requests.google, { play: reply({}, 404) })).status, 400);
  assertEquals(
    (await call(contract.requests.google, {
      play: { lineItems: [{ productId: "x", expiryTime: "2027-01-01T00:00:00Z" }] },
    })).status,
    400,
  );
  assertEquals((await call(contract.requests.google, { play: { testPurchase: {} } })).status, 400);
  const allowed = await call(contract.requests.google, {
    play: { testPurchase: {} },
    env: { PLAY_ALLOW_TEST_PURCHASES: "true" },
  });
  assertEquals(allowed.recorded[0].p_state.environment, "sandbox");
});

Deno.test("google: a token Google no longer keeps grants nothing", async () => {
  const result = await call(contract.requests.google, { play: reply({}, 410) });
  assertEquals([result.status, result.body, result.recorded.length], [200, contract.responses.none, 0]);
});

Deno.test("google: an outage or an unknown state is a 500, so the client retries", async () => {
  assertEquals((await call(contract.requests.google, { play: reply({}, 503) })).status, 500);
  assertEquals((await call(contract.requests.google, { play: { subscriptionState: "NEW" } })).status, 500);
  const unset = await call(contract.requests.google, { env: { GOOGLE_PLAY_SERVICE_ACCOUNT_JSON: "" } });
  assertEquals([unset.status, unset.logs.includes("missing configuration: GOOGLE_PLAY_SERVICE_ACCOUNT_JSON")], [
    500,
    true,
  ]);
});

Deno.test("rejects bad input and callers who are not signed in", async () => {
  for (const body of [{}, { platform: "web" }, { platform: "apple" }, { platform: "google", product_id: "x" }]) {
    assertEquals((await call(body)).status, 400);
  }
  await captureLogs(async () => {
    const response = await createHandler(testDeps({}, [authRoute()]))(post({}, {}));
    assertEquals([response.status, await response.json()], [401, { error: "unauthorized" }]);
  });
});

Deno.test("the purchase proof never reaches the logs", async () => {
  const body = await apple();
  assertEquals((await call(body)).logs.includes(body.signed_transaction.slice(0, 40)), false);
  assertEquals((await call(contract.requests.google)).logs.includes("play-token"), false);
});

Deno.test("google: a restore is accepted whatever account id the purchase carries", async () => {
  for (const externalAccountIdentifiers of [undefined, { obfuscatedExternalAccountId: crypto.randomUUID() }]) {
    const { status, recorded, logs } = await call(contract.requests.google, { play: { externalAccountIdentifiers } });
    assertEquals([status, recorded.length, logs.includes("purchase_for_other_account_id")], [200, 1, true]);
  }
});
