import { APPLE_BUNDLE_ID } from "../_shared/apple.ts";
import { type Deps, endpoint, invalid, isObject, json, type Log, readJson, requireEnv } from "../_shared/http.ts";
import { importPrivateKey, signJwt } from "../_shared/keys.ts";
import { adminClient, authenticate, rpc } from "../_shared/supabase.ts";

/**
 * DELETE: erases the account and everything stored for it, in one transaction.
 *
 * Optional body {"apple_authorization_code": "..."}: a fresh code from Sign in
 * with Apple. Supabase does not keep Apple's tokens, and App Review requires
 * revoking them, so the app asks for a new code and we exchange and revoke it.
 */
export const createHandler = (deps: Deps) =>
  endpoint(deps, "delete-account", ["DELETE"], async (ctx) => {
    const supabase = adminClient(deps);
    const user = await authenticate(ctx, supabase);

    const hasBody = ctx.req.body !== null && ctx.req.headers.get("Content-Length") !== "0";
    const code = hasBody ? (await readJson(ctx.req, 8_000)).apple_authorization_code : undefined;
    if (code !== undefined && (typeof code !== "string" || !code || code.length > 2_000)) {
      throw invalid({ apple_authorization_code: "must be a non-empty string" });
    }

    let appleRevoked: boolean | undefined;
    if (code) appleRevoked = await revokeApple(deps, ctx.log, code);
    else if (user.providers.includes("apple")) appleRevoked = false;

    // Raises, and rolls back, unless every row and the auth user are gone.
    const result = await rpc<{ auth_audit_log_erased: boolean }>(supabase, "delete_account", { p_user_id: user.id });
    if (result.auth_audit_log_erased !== true) {
      ctx.log("error", "auth_audit_log_not_erased", { detail: "grant DELETE on auth.audit_log_entries; see SETUP.md" });
    }

    ctx.log("info", "account_deleted", { userId: user.id, appleRevoked });
    return json({
      deleted: true,
      ...(appleRevoked === undefined ? {} : { apple_token_revoked: appleRevoked }),
    });
  });

/**
 * Best effort. Apple being unreachable must not stop someone from erasing their
 * data, so a failure is reported to the app, which can point to Settings.
 */
async function revokeApple(deps: Deps, log: Log, code: string): Promise<boolean> {
  try {
    const clientId = deps.env("APPLE_SIGN_IN_CLIENT_ID")?.trim() || APPLE_BUNDLE_ID;
    const key = await importPrivateKey(
      requireEnv(deps, "APPLE_SIGN_IN_PRIVATE_KEY"),
      "ES256",
      "APPLE_SIGN_IN_PRIVATE_KEY",
    );
    const now = Math.floor(deps.now().getTime() / 1000);
    const clientSecret = await signJwt(key, { alg: "ES256", kid: requireEnv(deps, "APPLE_SIGN_IN_KEY_ID") }, {
      iss: requireEnv(deps, "APPLE_TEAM_ID"),
      sub: clientId,
      aud: "https://appleid.apple.com",
      iat: now,
      exp: now + 300,
    });
    const post = (path: string, fields: Record<string, string>) =>
      deps.fetch(`https://appleid.apple.com/auth/${path}`, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ client_id: clientId, client_secret: clientSecret, ...fields }).toString(),
        signal: AbortSignal.timeout(10_000),
      });

    const exchange = await post("token", { grant_type: "authorization_code", code });
    const tokens = await exchange.json().catch(() => undefined);
    if (!exchange.ok || !isObject(tokens) || typeof tokens.refresh_token !== "string") {
      throw new Error(`code exchange failed: ${exchange.status}`);
    }
    const revoke = await post("revoke", { token: tokens.refresh_token, token_type_hint: "refresh_token" });
    await revoke.body?.cancel();
    if (!revoke.ok) throw new Error(`revoke failed: ${revoke.status}`);
    return true;
  } catch (error) {
    log("error", "apple_revoke_failed", { detail: String(error) });
    return false;
  }
}
