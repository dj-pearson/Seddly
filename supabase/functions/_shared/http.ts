/** Everything a handler takes from the outside world, so tests can replace it. */
export interface Deps {
  env(name: string): string | undefined;
  fetch: typeof fetch;
  now(): Date;
}

export const runtimeDeps: Deps = {
  env: (name) => Deno.env.get(name),
  fetch: (input, init) => fetch(input, init),
  now: () => new Date(),
};

/** Fails with a log line that names the missing secret. Callers only see `internal`. */
export function requireEnv(deps: Deps, name: string): string {
  const value = deps.env(name)?.trim();
  if (!value) throw new Error(`missing configuration: ${name}`);
  return value;
}

export type ErrorCode =
  | "unauthorized"
  | "subscription_required"
  | "invalid_request"
  | "not_found"
  | "method_not_allowed"
  | "rate_limited"
  | "ai_unavailable"
  | "model_output_invalid"
  | "internal";

const STATUS: Record<ErrorCode, number> = {
  unauthorized: 401,
  subscription_required: 403,
  invalid_request: 400,
  not_found: 404,
  method_not_allowed: 405,
  rate_limited: 429,
  ai_unavailable: 502,
  // The model answered, but not usably. Sending the same text again is not
  // expected to help, so this is a 4xx: clients treat it as final.
  model_output_invalid: 422,
  internal: 500,
};

export class HttpError extends Error {
  constructor(
    readonly code: ErrorCode,
    /** Logged, never sent to the caller. */
    readonly reason: string,
    readonly extra: { fields?: Record<string, string>; retryAfterSeconds?: number } = {},
  ) {
    super(`${code}: ${reason}`);
  }
}

export type Log = (level: "info" | "warn" | "error", action: string, fields?: Record<string, unknown>) => void;

export interface Context {
  req: Request;
  deps: Deps;
  log: Log;
}

const ALLOWED_ORIGINS = ["https://seddly.com", "https://www.seddly.com"];

function corsHeaders(req: Request, methods: string[]): Record<string, string> {
  const origin = req.headers.get("Origin");
  if (!origin || !ALLOWED_ORIGINS.includes(origin)) return { "Vary": "Origin" };
  return {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Methods": methods.join(", "),
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-request-id",
    "Access-Control-Expose-Headers": "retry-after, x-request-id",
    "Vary": "Origin",
  };
}

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

/**
 * Wraps a handler with method checks, CORS, security headers, request ids,
 * structured logs and the contract's `{"error": "<code>"}` bodies.
 */
export function endpoint(
  deps: Deps,
  name: string,
  methods: string[],
  handle: (ctx: Context) => Promise<Response>,
): (req: Request) => Promise<Response> {
  return async (req) => {
    const supplied = req.headers.get("X-Request-ID");
    const requestId = supplied && /^[\w-]{1,64}$/.test(supplied) ? supplied : crypto.randomUUID();
    const log: Log = (level, action, fields = {}) =>
      console[level](JSON.stringify({
        timestamp: deps.now().toISOString(),
        function: name,
        requestId,
        action,
        ...fields,
      }));

    let response: Response;
    if (req.method === "OPTIONS") {
      response = new Response(null, { status: 204 });
    } else {
      try {
        if (!methods.includes(req.method)) throw new HttpError("method_not_allowed", req.method);
        response = await handle({ req, deps, log });
      } catch (error) {
        response = errorResponse(error, log);
      }
    }

    const headers = new Headers(response.headers);
    for (
      const [key, value] of Object.entries({
        "X-Content-Type-Options": "nosniff",
        "X-Frame-Options": "DENY",
        "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
        "Cache-Control": "no-store",
        "X-Request-ID": requestId,
        ...corsHeaders(req, methods),
      })
    ) headers.set(key, value);
    return new Response(response.body, { status: response.status, headers });
  };
}

function errorResponse(error: unknown, log: Log): Response {
  if (!(error instanceof HttpError)) {
    log("error", "unhandled_error", { statusCode: 500, detail: String(error) });
    return json({ error: "internal" }, 500);
  }
  const status = STATUS[error.code];
  log(status >= 500 ? "error" : "warn", error.code, { statusCode: status, reason: error.reason });
  const { fields, retryAfterSeconds } = error.extra;
  const response = json({ error: error.code, ...(fields ? { fields } : {}) }, status);
  if (retryAfterSeconds !== undefined) response.headers.set("Retry-After", String(retryAfterSeconds));
  return response;
}

export type JsonObject = Record<string, unknown>;

export function isObject(value: unknown): value is JsonObject {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function invalid(fields: Record<string, string>): HttpError {
  return new HttpError("invalid_request", Object.keys(fields).slice(0, 10).join(", "), { fields });
}

/** Reads a JSON object, refusing bodies over `maxBytes` before parsing them. */
export async function readJson(req: Request, maxBytes: number): Promise<JsonObject> {
  const tooLarge = () => invalid({ body: `must not exceed ${maxBytes} bytes` });
  if (Number(req.headers.get("Content-Length") ?? 0) > maxBytes) throw tooLarge();

  const chunks: Uint8Array[] = [];
  let size = 0;
  for await (const chunk of req.body ?? []) {
    size += chunk.byteLength;
    if (size > maxBytes) throw tooLarge();
    chunks.push(chunk);
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }

  let value: unknown;
  try {
    value = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    throw invalid({ body: "must be valid JSON" });
  }
  if (!isObject(value)) throw invalid({ body: "must be a JSON object" });
  return value;
}
