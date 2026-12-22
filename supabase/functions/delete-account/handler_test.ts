import { assertEquals } from "jsr:@std/assert@1.0.16";
import { createHandler } from "./handler.ts";
import { jwtVerify } from "../_shared/deps.ts";
import { authRoute, captureLogs, fixture, NOW, pem, reply, rpcRoute, testDeps, USER_ID } from "../_shared/testing.ts";

const contract = await fixture("delete-account");
const key = await pem("ES256");
const appleEnv = { APPLE_SIGN_IN_PRIVATE_KEY: key.pem, APPLE_SIGN_IN_KEY_ID: "KID", APPLE_TEAM_ID: "TEAM" };

async function call(
  options: { body?: unknown; providers?: string[]; db?: unknown; env?: Record<string, string>; exchange?: Response } =
    {},
) {
  const deleted: unknown[] = [];
  const deps = testDeps(options.env ?? appleEnv, [
    authRoute(options.providers),
    rpcRoute({
      delete_account: (args: unknown) => {
        deleted.push(args);
        return options.db ?? { auth_audit_log_erased: true };
      },
    }),
    (url) => {
      if (url.href === "https://appleid.apple.com/auth/token") {
        return options.exchange ?? reply({ refresh_token: "r1" });
      }
      if (url.href === "https://appleid.apple.com/auth/revoke") return new Response(null, { status: 200 });
    },
  ]);
  let response!: Response;
  const logs = await captureLogs(async () => {
    response = await createHandler(deps)(
      new Request("http://f.test/", {
        method: "DELETE",
        headers: { Authorization: "Bearer good" },
        body: options.body === undefined ? undefined : JSON.stringify(options.body),
      }),
    );
  });
  return {
    status: response.status,
    body: await response.json(),
    deleted,
    logs,
    apple: deps.calls.filter((c) => c.url.includes("appleid")),
  };
}

Deno.test("deletes the caller's account", async () => {
  const { status, body, deleted } = await call();
  assertEquals([status, body, deleted], [200, contract.responses.no_apple, [{ p_user_id: USER_ID }]]);
});

Deno.test("anything left behind is a 500, never deleted: true", async () => {
  const { status, body } = await call({ db: reply({ code: "P0001", message: "account deletion incomplete" }, 400) });
  assertEquals([status, body], [500, { error: "internal" }]);
});

Deno.test("a fresh Apple code is exchanged and the token revoked", async () => {
  const { body, apple } = await call({ body: contract.request_with_apple_code, providers: ["apple"] });
  assertEquals(body, contract.responses.apple_revoked);
  const [exchange, revoke] = apple.map((c) => new URLSearchParams(c.body));
  assertEquals([exchange.get("code"), exchange.get("client_id")], ["c1234.0.mrqw.example", "com.pearsonmedia.Seddly"]);
  assertEquals([revoke.get("token"), revoke.get("token_type_hint")], ["r1", "refresh_token"]);
  const { payload, protectedHeader } = await jwtVerify(exchange.get("client_secret")!, key.publicKey, {
    currentDate: NOW,
  });
  assertEquals([payload.iss, payload.sub, payload.aud, protectedHeader.kid], [
    "TEAM",
    "com.pearsonmedia.Seddly",
    "https://appleid.apple.com",
    "KID",
  ]);
});

Deno.test("deletion goes ahead, and says so, when Apple could not be told", async () => {
  const cases = [
    { providers: ["apple"] },
    { body: contract.request_with_apple_code, exchange: reply({ error: "invalid_grant" }, 400) },
    { body: contract.request_with_apple_code, env: {} },
  ];
  for (const options of cases) {
    const { status, body, deleted } = await call(options);
    assertEquals([status, body, deleted.length], [200, contract.responses.apple_not_revoked, 1]);
  }
});

Deno.test("a malformed code deletes nothing", async () => {
  const { status, deleted } = await call({ body: { apple_authorization_code: 5 } });
  assertEquals([status, deleted.length], [400, 0]);
});

Deno.test("an auth log we may not erase is reported to the operator", async () => {
  const { status, logs } = await call({ db: { auth_audit_log_erased: false } });
  assertEquals([status, logs.includes("auth_audit_log_not_erased")], [200, true]);
});
