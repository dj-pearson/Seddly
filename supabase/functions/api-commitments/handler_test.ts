import { assertEquals } from "jsr:@std/assert@1.0.16";
import { createHandler } from "./handler.ts";
import { authRoute, captureLogs, LIMIT_OK, reply, rpcRoute, testDeps, USER_ID } from "../_shared/testing.ts";

const ID = "7f1c2a9e-3b54-4d1a-9c55-0a6f3c1d2e4b";

async function call(
  method: string,
  query = "",
  body?: unknown,
  options: { rows?: unknown; total?: number; entitled?: boolean; status?: number; headers?: Record<string, string> } =
    {},
) {
  const deps = testDeps({}, [
    authRoute(),
    rpcRoute({ has_entitlement: options.entitled ?? true, consume_rate_limit: LIMIT_OK }),
    (url) =>
      url.pathname === "/rest/v1/commitments"
        ? reply(options.rows ?? [{ id: ID }], options.status ?? 200, { "Content-Range": `0-0/${options.total ?? 1}` })
        : undefined,
  ]);
  let response!: Response;
  await captureLogs(async () => {
    response = await createHandler(deps)(
      new Request(`http://f.test/api-commitments${query}`, {
        method,
        headers: { Authorization: "Bearer good", Origin: "https://seddly.com", ...options.headers },
        body: body === undefined ? undefined : JSON.stringify(body),
      }),
    );
  });
  const query_ = deps.calls.find((c) => c.url.includes("/rest/v1/commitments"));
  return {
    status: response.status,
    headers: response.headers,
    body: await response.json(),
    db: query_ && {
      method: query_.method,
      params: new URL(query_.url).searchParams,
      body: query_.body ? JSON.parse(query_.body) : undefined,
    },
  };
}

Deno.test("list: owner, live rows, filters, page and total", async () => {
  const { status, body, db, headers } = await call(
    "GET",
    "?status=pending&entity=50%25_off&limit=10&offset=20",
    undefined,
    { total: 57 },
  );
  assertEquals([status, body], [200, { data: [{ id: ID }], pagination: { limit: 10, offset: 20, total: 57 } }]);
  assertEquals(db?.params.get("user_id"), `eq.${USER_ID}`);
  assertEquals(db?.params.get("deleted_at"), "is.null");
  assertEquals(db?.params.get("status"), "eq.pending");
  assertEquals(db?.params.get("entity_name"), "ilike.%50\\%\\_off%");
  assertEquals(headers.get("Access-Control-Allow-Origin"), "https://seddly.com");
});

Deno.test("list: bad filters are a 400", async () => {
  for (const query of ["?status=nope", "?limit=0", "?limit=101", "?limit=ten", "?offset=-1", "?entity=", "?id=1"]) {
    const { status, db } = await call("GET", query);
    assertEquals([status, db], [400, undefined], query);
  }
});

Deno.test("get: a missing row is a 404", async () => {
  const { status, body, db } = await call("GET", `?id=${ID}`, undefined, { rows: [] });
  assertEquals([status, body], [404, { error: "not_found" }]);
  assertEquals([db?.params.get("id"), db?.params.get("user_id")], [`eq.${ID}`, `eq.${USER_ID}`]);
});

Deno.test("create: zero is a value, and the owner comes from the token", async () => {
  const { status, db } = await call("POST", "", {
    entity_name: "Acme",
    summary: "Pay",
    confidence: 0,
    dollar_amount: 0,
  }, { rows: { id: ID } });
  assertEquals(status, 201);
  assertEquals(db?.body, {
    full_text: "Pay",
    confidence: 0,
    entity_name: "Acme",
    summary: "Pay",
    dollar_amount: 0,
    source: "manual",
    user_id: USER_ID,
  });
});

const valid = { entity_name: "Acme", summary: "Pay" };
const badCreates: Record<string, unknown>[] = [
  {},
  { summary: "Pay" },
  { ...valid, user_id: "x" },
  { ...valid, status: "done" },
  { ...valid, category: "misc" },
  { ...valid, deadline: "tomorrow" },
  { ...valid, deadline: "2026-02-31" },
  { ...valid, dollar_amount: "5" },
  { ...valid, dollar_amount: -1 },
  { ...valid, dollar_amount: 1e9 },
  { ...valid, confidence: 11 },
  { ...valid, confidence: 5.5 },
  { ...valid, summary: "x".repeat(1001) },
  { ...valid, notes: "x".repeat(10_001) },
];
Deno.test("create: bad input is a 400 that names the field", async () => {
  for (const body of badCreates) {
    const { status, body: reply, db } = await call("POST", "", body);
    assertEquals([status, reply.error, db], [400, "invalid_request", undefined], JSON.stringify(body).slice(0, 80));
    assertEquals(Object.keys(reply.fields).length > 0, true);
  }
});

Deno.test("update: only sent fields change, null clears, live rows of the owner only", async () => {
  const { status, db } = await call("PATCH", "", { id: ID, notes: null, status: "fulfilled" });
  assertEquals([status, db?.method, db?.body], [200, "PATCH", { notes: null, status: "fulfilled" }]);
  assertEquals([db?.params.get("user_id"), db?.params.get("deleted_at")], [`eq.${USER_ID}`, "is.null"]);
  assertEquals((await call("PATCH", "", { id: ID, notes: "x" }, { rows: [] })).status, 404);
  for (const body of [{ id: ID }, { notes: "x" }, { id: "1", notes: "x" }, { id: ID, summary: "" }]) {
    assertEquals((await call("PATCH", "", body)).status, 400);
  }
});

Deno.test("delete: sets deleted_at, so the deletion syncs", async () => {
  const { status, body, db } = await call("DELETE", `?id=${ID}`);
  assertEquals([status, body], [200, { deleted: true }]);
  assertEquals([db?.method, db?.body], ["PATCH", { deleted_at: "2026-12-22T12:00:00.000Z" }]);
  assertEquals((await call("DELETE", `?id=${ID}`, undefined, { rows: [] })).status, 404);
  assertEquals((await call("DELETE")).status, 400);
});

Deno.test("a database failure is a 500 without details", async () => {
  const { status, body } = await call("GET", "", undefined, {
    status: 500,
    rows: { code: "XX000", message: "secret" },
  });
  assertEquals([status, body], [500, { error: "internal" }]);
});

Deno.test("needs Pro+ and a user token; X-API-Key is not a credential", async () => {
  assertEquals((await call("GET", "", undefined, { entitled: false })).status, 403);
  assertEquals((await call("GET", "", undefined, { headers: { Authorization: "", "X-API-Key": "k" } })).status, 401);
  const preflight = createHandler(testDeps({}, []))(
    new Request("http://f.test/", { method: "OPTIONS", headers: { Origin: "https://seddly.com" } }),
  );
  assertEquals((await preflight).headers.get("Access-Control-Allow-Headers")?.includes("x-api-key"), false);
});
