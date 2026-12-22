import { createClient, type SupabaseClient } from "./deps.ts";
import { type Context, type Deps, HttpError, requireEnv } from "./http.ts";

export type Tier = "pro" | "pro_plus";
export type { SupabaseClient };

/** Service-role client. It bypasses row level security: filter by user in every query. */
export function adminClient(deps: Deps): SupabaseClient {
  return createClient(requireEnv(deps, "SUPABASE_URL"), requireEnv(deps, "SUPABASE_SERVICE_ROLE_KEY"), {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: deps.fetch },
  });
}

export interface User {
  id: string;
  /** Identity providers linked to the account, such as "apple". Empty when anonymous. */
  providers: string[];
}

/** Resolves the caller from their JWT, or fails with 401. */
export async function authenticate(ctx: Context, supabase: SupabaseClient): Promise<User> {
  const token = /^Bearer (\S+)$/i.exec(ctx.req.headers.get("Authorization") ?? "")?.[1];
  if (!token) throw new HttpError("unauthorized", "no bearer token");
  const { data, error } = await supabase.auth.getUser(token);
  if (error) {
    // Only an answer from the auth server may sign a client out. An outage may not.
    const status = error.status ?? 0;
    if (status >= 400 && status < 500 && status !== 429) throw new HttpError("unauthorized", error.code ?? error.name);
    throw new Error(`auth server unavailable: ${error.name} ${status}`);
  }
  const providers = data.user.app_metadata?.providers;
  return { id: data.user.id, providers: Array.isArray(providers) ? providers : [] };
}

/** Calls a database function, turning any database error into an exception. */
export async function rpc<T>(supabase: SupabaseClient, name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(`database function ${name} failed: ${error.code} ${error.message}`);
  return data as T;
}

export async function requireEntitlement(supabase: SupabaseClient, userId: string, tier: Tier): Promise<void> {
  const entitled = await rpc<boolean>(supabase, "has_entitlement", { uid: userId, min_tier: tier });
  if (entitled !== true) throw new HttpError("subscription_required", `needs ${tier}`);
}

export interface Limit {
  action: string;
  max: number;
  windowSeconds: number;
}

/** Takes one unit from each limit in order, or fails with 429. */
export async function consumeLimits(supabase: SupabaseClient, userId: string, limits: Limit[]): Promise<void> {
  for (const { action, max, windowSeconds } of limits) {
    const [result] = await rpc<{ allowed: boolean; retry_after_seconds: number }[]>(supabase, "consume_rate_limit", {
      p_user_id: userId,
      p_action: action,
      p_limit: max,
      p_window_seconds: windowSeconds,
    });
    if (result?.allowed !== true) {
      throw new HttpError("rate_limited", action, { retryAfterSeconds: result?.retry_after_seconds ?? windowSeconds });
    }
  }
}

export const DAY_SECONDS = 86_400;

/** A positive whole number from the environment, or the default when unset. */
export function limitFromEnv(deps: Deps, name: string, fallback: number): number {
  const raw = deps.env(name)?.trim();
  if (!raw) return fallback;
  const value = Number(raw);
  if (!Number.isInteger(value) || value < 1) throw new Error(`invalid configuration: ${name} must be a whole number`);
  return value;
}
