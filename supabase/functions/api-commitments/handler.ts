import {
  type Context,
  type Deps,
  endpoint,
  HttpError,
  invalid,
  json,
  type JsonObject,
  readJson,
} from "../_shared/http.ts";
import {
  adminClient,
  authenticate,
  consumeLimits,
  requireEntitlement,
  type SupabaseClient,
} from "../_shared/supabase.ts";
import { Checker, COMMITMENT_CATEGORIES, COMMITMENT_STATUSES } from "../_shared/validate.ts";

const MAX_BODY_BYTES = 128_000;
const COLUMNS =
  "id, entity_name, summary, full_text, deadline, dollar_amount, status, confidence, ai_reasoning, source, category, " +
  "screenshot_date, notes, custom_status_label, workflow_id, created_at, updated_at";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * REST access to the caller's commitments. Pro+ only, authenticated with the
 * same user JWT as every other function.
 *   GET    ?status=&entity=&limit=&offset=   list, newest first
 *   GET    ?id=<uuid>                        one
 *   POST   {entity_name, summary, ...}       create
 *   PATCH  {id, ...}                         update
 *   DELETE ?id=<uuid>                        soft delete, synced to every device
 */
export const createHandler = (deps: Deps) =>
  endpoint(deps, "api-commitments", ["GET", "POST", "PATCH", "DELETE"], async (ctx) => {
    const supabase = adminClient(deps);
    const user = await authenticate(ctx, supabase);
    await requireEntitlement(supabase, user.id, "pro_plus");
    await consumeLimits(supabase, user.id, [{ action: "api-commitments", max: 60, windowSeconds: 60 }]);

    const params = new URL(ctx.req.url).searchParams;
    switch (ctx.req.method) {
      case "GET":
        return params.has("id") ? await get(supabase, user.id, params) : await list(supabase, user.id, params);
      case "POST":
        return await create(supabase, user.id, ctx);
      case "PATCH":
        return await update(supabase, user.id, ctx);
      default:
        return await remove(ctx, supabase, user.id, params);
    }
  });

/** Every query goes through here or through create(), which both pin the owner. */
function idParam(params: URLSearchParams): string {
  const id = params.get("id") ?? "";
  if (!UUID.test(id)) throw invalid({ id: "must be a UUID" });
  return id;
}

function one(result: { data: unknown; error: { code: string; message: string } | null }): unknown {
  if (result.error) throw new Error(`database error: ${result.error.code} ${result.error.message}`);
  if (!result.data) throw new HttpError("not_found", "no such commitment");
  return result.data;
}

async function get(supabase: SupabaseClient, userId: string, params: URLSearchParams): Promise<Response> {
  return json(one(
    await supabase.from("commitments").select(COLUMNS)
      .eq("id", idParam(params)).eq("user_id", userId).is("deleted_at", null).maybeSingle(),
  ));
}

async function list(supabase: SupabaseClient, userId: string, params: URLSearchParams): Promise<Response> {
  const check = new Checker();
  const number = (name: string, fallback: number, min: number, max: number) =>
    params.has(name) ? check.integer(name, Number(params.get(name) || NaN), min, max) : fallback;
  const limit = number("limit", 50, 1, 100);
  const offset = number("offset", 0, 0, 1_000_000);
  const status = params.has("status") ? check.oneOf("status", params.get("status"), COMMITMENT_STATUSES) : null;
  const entity = params.has("entity") ? check.text("entity", params.get("entity"), 200) : null;
  check.done();

  let query = supabase.from("commitments").select(COLUMNS, { count: "exact" })
    .eq("user_id", userId).is("deleted_at", null);
  if (status) query = query.eq("status", status);
  // Escape LIKE wildcards, so "50%" searches for the text "50%".
  if (entity) query = query.ilike("entity_name", `%${entity.replace(/[\\%_]/g, "\\$&")}%`);
  const { data, error, count } = await query
    .order("created_at", { ascending: false }).order("id").range(offset, offset + limit - 1);
  // PostgREST answers 416 when the offset is past the end. That page is empty, not an error.
  if (error && error.code !== "PGRST103") throw new Error(`database error: ${error.code} ${error.message}`);
  return json({ data: data ?? [], pagination: { limit, offset, total: count } });
}

/** Checks the fields that were sent. Unknown fields are an error, so typos are noticed. */
function parseFields(body: JsonObject, allowed: string[]): { check: Checker; values: JsonObject } {
  const check = new Checker();
  const values: JsonObject = {};
  for (const [field, value] of Object.entries(body)) {
    if (!allowed.includes(field)) {
      check.errors[field] = "unexpected field";
      continue;
    }
    switch (field) {
      case "entity_name":
        values[field] = check.text(field, value, 200);
        break;
      case "summary":
        values[field] = check.text(field, value, 1_000);
        break;
      case "full_text":
        values[field] = check.text(field, value, 20_000);
        break;
      case "ai_reasoning":
        values[field] = check.optionalText(field, value, 5_000);
        break;
      case "notes":
        values[field] = check.optionalText(field, value, 10_000);
        break;
      case "deadline":
        values[field] = check.optionalDate(field, value);
        break;
      case "dollar_amount":
        values[field] = check.optionalAmount(field, value);
        break;
      case "status":
        values[field] = check.oneOf(field, value, COMMITMENT_STATUSES);
        break;
      case "category":
        values[field] = check.oneOf(field, value, COMMITMENT_CATEGORIES);
        break;
      case "confidence":
        values[field] = check.integer(field, value, 0, 10);
        break;
    }
  }
  return { check, values };
}

const EDITABLE = [
  "entity_name",
  "summary",
  "full_text",
  "deadline",
  "dollar_amount",
  "status",
  "category",
  "notes",
];

async function create(supabase: SupabaseClient, userId: string, ctx: Context): Promise<Response> {
  const body = await readJson(ctx.req, MAX_BODY_BYTES);
  const { check, values } = parseFields(body, [...EDITABLE, "confidence", "ai_reasoning"]);
  for (const field of ["entity_name", "summary"]) {
    if (!(field in body)) check.errors[field] = "required";
  }
  check.done();
  const row = {
    full_text: values.summary,
    // Entered by the user, so nothing about it is uncertain.
    confidence: 10,
    ...values,
    source: "manual",
    user_id: userId,
  };
  return json(one(await supabase.from("commitments").insert(row).select(COLUMNS).single()), 201);
}

async function update(supabase: SupabaseClient, userId: string, ctx: Context): Promise<Response> {
  const { id, ...fields } = await readJson(ctx.req, MAX_BODY_BYTES);
  const { check, values } = parseFields(fields, EDITABLE);
  if (typeof id !== "string" || !UUID.test(id)) check.errors.id = "must be a UUID";
  else if (Object.keys(fields).length === 0) check.errors.body = "has no field to change";
  check.done();
  return json(one(
    await supabase.from("commitments").update(values)
      .eq("id", id as string).eq("user_id", userId).is("deleted_at", null).select(COLUMNS).maybeSingle(),
  ));
}

async function remove(ctx: Context, supabase: SupabaseClient, userId: string, params: URLSearchParams) {
  one(
    await supabase.from("commitments").update({ deleted_at: ctx.deps.now().toISOString() })
      .eq("id", idParam(params)).eq("user_id", userId).is("deleted_at", null).select("id").maybeSingle(),
  );
  return json({ deleted: true });
}
