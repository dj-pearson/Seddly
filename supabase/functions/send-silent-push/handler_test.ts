import { assertEquals } from "jsr:@std/assert@1.0.16";
import { createHandler } from "./handler.ts";
import { jwtVerify } from "../_shared/deps.ts";
import { captureLogs, pem, post, reply, rpcRoute, testDeps } from "../_shared/testing.ts";

const key = await pem("ES256");

async function run(
  tokens: string[],
  apns: (token: string) => Response = () => new Response(null, { status: 200 }),
  options: { env?: Record<string, string>; secret?: string } = {},
) {
  const pruned: unknown[] = [];
  const deps = testDeps({
    CRON_SECRET: "cron",
    APNS_PRIVATE_KEY: btoa(key.pem),
    APNS_KEY_ID: "KID",
    APNS_TEAM_ID: "TEAM",
    ...options.env,
  }, [
    rpcRoute({
      list_push_targets: ({ p_after, p_limit }: { p_after: string | null; p_limit: number }) =>
        tokens.filter((t) => t > (p_after ?? "")).slice(0, p_limit).map((token) => ({ token })),
      prune_device_token: (args: unknown) => {
        pruned.push(args);
        return null;
      },
    }),
    (url) => url.hostname.endsWith("push.apple.com") ? apns(url.pathname.split("/").pop()!) : undefined,
  ]);
  let response!: Response;
  const logs = await captureLogs(async () => {
    response = await createHandler(deps)(post({}, { "X-Cron-Secret": options.secret ?? "cron" }));
  });
  return {
    status: response.status,
    body: await response.json(),
    pruned,
    logs,
    pushes: deps.calls.filter((c) => c.url.includes("push.apple.com")),
  };
}

const many = Array.from({ length: 1203 }, (_, i) => `t${String(i).padStart(5, "0")}`);

Deno.test("reaches every device across pages, once", async () => {
  const { status, body, pushes } = await run(many);
  assertEquals([status, body], [200, { sent: 1203, failed: 0, pruned: 0 }]);
  assertEquals(new Set(pushes.map((p) => p.url)).size, 1203);
});

Deno.test("sends a background push with a valid provider token", async () => {
  const { pushes: [push] } = await run(["abc"]);
  assertEquals([push.url, push.body], ["https://api.push.apple.com/3/device/abc", '{"aps":{"content-available":1}}']);
  assertEquals(
    [push.headers.get("apns-topic"), push.headers.get("apns-push-type"), push.headers.get("apns-priority")],
    [
      "com.pearsonmedia.Seddly",
      "background",
      "5",
    ],
  );
  const jwt = push.headers.get("authorization")!.replace("bearer ", "");
  const { payload, protectedHeader } = await jwtVerify(jwt, key.publicKey);
  assertEquals([payload.iss, protectedHeader.alg, protectedHeader.kid], ["TEAM", "ES256", "KID"]);
});

Deno.test("410 prunes the token with Apple's timestamp; other errors keep it", async () => {
  const { body, pruned } = await run(
    ["dead", "odd", "ok"],
    (token) =>
      token === "dead"
        ? reply({ reason: "Unregistered", timestamp: 1766361600000 }, 410)
        : token === "odd"
        ? reply({ reason: "BadDeviceToken" }, 400)
        : new Response(null, { status: 200 }),
  );
  assertEquals(body, { sent: 1, failed: 1, pruned: 1 });
  assertEquals(pruned, [{ p_token: "dead", p_invalid_since: "2025-12-22T00:00:00.000Z" }]);
});

Deno.test("a run that reached no one is a failure", async () => {
  assertEquals((await run(["a"], () => reply({ reason: "InternalServerError" }, 500))).status, 500);
  const wrongKey = await run(["a"], () => reply({ reason: "InvalidProviderToken" }, 403));
  assertEquals([wrongKey.status, wrongKey.logs.includes("InvalidProviderToken")], [500, true]);
});

Deno.test("fails loudly when not configured", async () => {
  for (const name of ["CRON_SECRET", "APNS_PRIVATE_KEY", "APNS_KEY_ID", "APNS_TEAM_ID"]) {
    const { status, logs } = await run([], undefined, { env: { [name]: "" } });
    assertEquals([status, logs.includes(`missing configuration: ${name}`)], [500, true]);
  }
  assertEquals((await run([], undefined, { env: { APNS_PRIVATE_KEY: "nonsense" } })).status, 500);
  assertEquals((await run([], undefined, { env: { APNS_ENVIRONMENT: "dev" } })).status, 500);
});

Deno.test("needs the cron secret", async () => {
  for (const secret of ["", "wrong"]) {
    const { status, pushes } = await run(["a"], undefined, { secret });
    assertEquals([status, pushes.length], [401, 0]);
  }
});

Deno.test("sandbox uses Apple's sandbox host", async () => {
  const { pushes } = await run(["a"], undefined, { env: { APNS_ENVIRONMENT: "sandbox" } });
  assertEquals(new URL(pushes[0].url).hostname, "api.sandbox.push.apple.com");
});
