import { assertEquals } from "jsr:@std/assert@1.0.16";
import { createHandler } from "./handler.ts";
import { SignJWT } from "../_shared/deps.ts";
import { importPrivateKey } from "../_shared/keys.ts";
import {
  captureLogs,
  googleRoute,
  NOW,
  pem,
  playSubscription,
  post,
  reply,
  rpcRoute,
  testDeps,
  USER_ID,
} from "../_shared/testing.ts";

const google = await pem("RS256");
const signingKey = await importPrivateKey(google.pem, "RS256", "test");
const seconds = Math.floor(NOW.getTime() / 1000);
const claims = {
  iss: "https://accounts.google.com",
  aud: "https://project.supabase.co/functions/v1/play-rtdn-webhook",
  email: "pubsub@project.iam.gserviceaccount.com",
  email_verified: true,
  iat: seconds,
  exp: seconds + 3600,
};
const sign = (overrides: Record<string, unknown> = {}, key = signingKey) =>
  new SignJWT({ ...claims, ...overrides }).setProtectedHeader({ alg: "RS256" }).sign(key);

async function push(
  notification: unknown,
  options: { token?: string; play?: Record<string, unknown> | Response; outcome?: string } = {},
) {
  // deno-lint-ignore no-explicit-any
  const events: any[] = [];
  const acknowledged: string[] = [];
  const deps = testDeps({
    GOOGLE_RTDN_AUDIENCE: claims.aud,
    GOOGLE_RTDN_SERVICE_ACCOUNT_EMAIL: claims.email,
    GOOGLE_PLAY_SERVICE_ACCOUNT_JSON: JSON.stringify({ client_email: "a@b", private_key: google.pem }),
  }, [
    rpcRoute({
      process_subscription_event: (args: unknown) => {
        events.push(args);
        return options.outcome ?? "applied";
      },
    }),
    googleRoute(
      () => options.play instanceof Response ? options.play : reply(playSubscription(options.play)),
      acknowledged,
    ),
  ]);
  const body = {
    message: { messageId: "m-1", data: btoa(JSON.stringify(notification)) },
    subscription: "projects/p/subscriptions/s",
  };
  let status = 0;
  await captureLogs(async () => {
    const headers: Record<string, string> = {};
    const token = options.token ?? await sign();
    if (token) headers.Authorization = `Bearer ${token}`;
    status = (await createHandler(deps, () => Promise.resolve(google.publicKey))(post(body, headers))).status;
  });
  return { status, events, acknowledged };
}

const change = (notificationType: number) => ({
  version: "1.0",
  packageName: "com.pearsonmedia.seddly",
  eventTimeMillis: String(NOW.getTime()),
  subscriptionNotification: { version: "1.0", notificationType, purchaseToken: "tok" },
});

Deno.test("a change is looked up at Google and recorded", async () => {
  const { status, events, acknowledged } = await push(change(4), {
    play: {
      acknowledgementState: "ACKNOWLEDGEMENT_STATE_PENDING",
      linkedPurchaseToken: "old",
      externalAccountIdentifiers: { obfuscatedExternalAccountId: USER_ID },
    },
  });
  assertEquals([status, events.length, acknowledged.length], [200, 1, 1]);
  const [event] = events;
  assertEquals(
    [
      event.p_platform,
      event.p_event_id,
      event.p_event_type,
      event.p_purchase_key,
      event.p_replaces_key,
      event.p_owner_hint,
    ],
    ["google", "m-1", "4", "tok", "old", USER_ID],
  );
  assertEquals([event.p_state.tier, event.p_state.status], ["pro_plus", "active"]);
});

Deno.test("a revoked subscription is revoked, not just expired", async () => {
  const { events } = await push(change(12), { play: { subscriptionState: "SUBSCRIPTION_STATE_EXPIRED" } });
  assertEquals(events[0].p_state.status, "revoked");
});

Deno.test("a purchase nobody owns yet is stored but not acknowledged", async () => {
  const { status, acknowledged } = await push(change(4), {
    outcome: "unmatched",
    play: { acknowledgementState: "ACKNOWLEDGEMENT_STATE_PENDING" },
  });
  assertEquals([status, acknowledged.length], [200, 0]);
});

Deno.test("an account id that is not a user id is not used", async () => {
  const { events } = await push(change(4), {
    play: { externalAccountIdentifiers: { obfuscatedExternalAccountId: "'; drop" } },
  });
  assertEquals(events[0].p_owner_hint, null);
});

Deno.test("notifications that need nothing are acknowledged", async () => {
  const other = { ...change(4), packageName: "com.example.other" };
  const test = { packageName: "com.pearsonmedia.seddly", testNotification: { version: "1.0" } };
  for (const notification of [other, test]) {
    const { status, events } = await push(notification);
    assertEquals([status, events.length], [200, 0]);
  }
  for (const play of [reply({}, 410), reply({}, 404)]) {
    const { status, events } = await push(change(13), { play });
    assertEquals([status, events.length], [200, 0]);
  }
});

Deno.test("an outage at Google is a 500, so Pub/Sub retries", async () => {
  assertEquals((await push(change(4), { play: reply({}, 500) })).status, 500);
});

Deno.test("only our own Pub/Sub subscription is accepted", async () => {
  const other = await importPrivateKey((await pem("RS256")).pem, "RS256", "test");
  const tokens = [
    "",
    "garbage",
    await sign({}, other),
    await sign({ iss: "https://evil.test" }),
    await sign({ aud: "https://someone-else.test" }),
    await sign({ email: "attacker@evil.iam.gserviceaccount.com" }),
    await sign({ email_verified: false }),
    await sign({ exp: seconds - 3600 }),
  ];
  for (const token of tokens) {
    const { status, events } = await push(change(4), { token });
    assertEquals([status, events.length], [401, 0]);
  }
});
