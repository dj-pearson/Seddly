import { APPLE_BUNDLE_ID } from "../_shared/apple.ts";
import { type Deps, endpoint, HttpError, isObject, json, type Log, requireEnv } from "../_shared/http.ts";
import { importPrivateKey, secretsMatch, signJwt } from "../_shared/keys.ts";
import { adminClient, rpc } from "../_shared/supabase.ts";

const PAGE_SIZE = 500;
const PARALLEL = 25;

/** POST with X-Cron-Secret: wakes every paid iOS device. Called by a scheduler. */
export const createHandler = (deps: Deps) =>
  endpoint(deps, "send-silent-push", ["POST"], async (ctx) => {
    if (!await secretsMatch(ctx.req.headers.get("X-Cron-Secret") ?? "", requireEnv(deps, "CRON_SECRET"))) {
      throw new HttpError("unauthorized", "bad cron secret");
    }

    const push = await createSender(deps, ctx.log);
    const supabase = adminClient(deps);
    const totals = { sent: 0, failed: 0, pruned: 0 };
    let after: string | null = null;
    while (true) {
      const page: { token: string }[] = await rpc(supabase, "list_push_targets", {
        p_after: after,
        p_limit: PAGE_SIZE,
      });
      for (let i = 0; i < page.length; i += PARALLEL) {
        await Promise.all(
          page.slice(i, i + PARALLEL).map(async ({ token }) => {
            const result = await push(token);
            if (result.outcome === "gone") {
              await rpc(supabase, "prune_device_token", { p_token: token, p_invalid_since: result.since });
              totals.pruned++;
            } else totals[result.outcome]++;
          }),
        );
      }
      if (page.length < PAGE_SIZE) break;
      after = page[page.length - 1].token;
    }

    ctx.log(totals.failed > 0 ? "warn" : "info", "push_completed", totals);
    // A scheduler only looks at the status. Do not report a run that reached no one as a success.
    if (totals.failed > 0 && totals.sent === 0) throw new Error("every push failed");
    return json(totals);
  });

type PushResult = { outcome: "sent" | "failed" } | { outcome: "gone"; since: string | null };

async function createSender(deps: Deps, log: Log): Promise<(token: string) => Promise<PushResult>> {
  const environment = deps.env("APNS_ENVIRONMENT")?.trim() || "production";
  if (environment !== "production" && environment !== "sandbox") {
    throw new Error("invalid configuration: APNS_ENVIRONMENT must be production or sandbox");
  }
  const host = environment === "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com";
  const key = await importPrivateKey(requireEnv(deps, "APNS_PRIVATE_KEY"), "ES256", "APNS_PRIVATE_KEY");
  const jwt = await signJwt(key, { alg: "ES256", kid: requireEnv(deps, "APNS_KEY_ID") }, {
    iss: requireEnv(deps, "APNS_TEAM_ID"),
    iat: Math.floor(deps.now().getTime() / 1000),
  });

  return async (token) => {
    let response: Response;
    let body: unknown;
    try {
      response = await deps.fetch(`https://${host}/3/device/${token}`, {
        method: "POST",
        headers: {
          authorization: `bearer ${jwt}`,
          "apns-topic": APPLE_BUNDLE_ID,
          "apns-push-type": "background",
          "apns-priority": "5",
        },
        body: JSON.stringify({ aps: { "content-available": 1 } }),
        signal: AbortSignal.timeout(10_000),
      });
      body = await response.json().catch(() => undefined);
    } catch (error) {
      log("warn", "apns_unreachable", { detail: error instanceof Error ? error.name : "unknown" });
      return { outcome: "failed" };
    }
    if (response.ok) return { outcome: "sent" };

    const reason = isObject(body) ? body.reason : undefined;
    if (response.status === 410) {
      const since = isObject(body) && typeof body.timestamp === "number"
        ? new Date(body.timestamp).toISOString()
        : null;
      return { outcome: "gone", since };
    }
    // Our credentials are wrong, so every other push will fail the same way.
    if (response.status === 403) throw new Error(`APNs rejected our credentials: ${reason}`);
    log("warn", "apns_rejected", { status: response.status, reason });
    return { outcome: "failed" };
  };
}
