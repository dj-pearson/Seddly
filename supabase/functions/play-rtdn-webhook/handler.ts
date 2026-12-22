import { createRemoteJWKSet, type JWTVerifyGetKey } from "../_shared/deps.ts";
import { fetchPlayPurchase, PLAY_PACKAGE_NAME, verifyPubSubToken } from "../_shared/google.ts";
import { type Deps, endpoint, HttpError, invalid, isObject, json, type JsonObject, readJson } from "../_shared/http.ts";
import { processEvent, PurchaseRejected } from "../_shared/purchases.ts";
import { adminClient } from "../_shared/supabase.ts";

const GOOGLE_KEYS = createRemoteJWKSet(new URL("https://www.googleapis.com/oauth2/v3/certs"));

/**
 * POST: Google Play real-time developer notifications, pushed by Pub/Sub with a
 * Google-signed OIDC token. A notification only says that something changed, so
 * the state always comes from the Play Developer API.
 */
export function createHandler(deps: Deps, keys: JWTVerifyGetKey = GOOGLE_KEYS) {
  return endpoint(deps, "play-rtdn-webhook", ["POST"], async (ctx) => {
    if (!await verifyPubSubToken(deps, ctx.req, keys)) throw new HttpError("unauthorized", "bad OIDC token");

    const envelope = await readJson(ctx.req, 256_000);
    const message = isObject(envelope.message) ? envelope.message : {};
    const messageId = message.messageId;
    const notification = decode(message.data);
    if (typeof messageId !== "string" || !notification) throw invalid({ message: "is not a Pub/Sub push" });

    // Answer 200 to anything we will never act on, or Pub/Sub redelivers it for days.
    const ignore = (reason: string) => {
      ctx.log("info", "notification_ignored", { messageId, reason });
      return json({ ok: true });
    };
    if (notification.packageName !== PLAY_PACKAGE_NAME) return ignore("other package");
    const subscription = notification.subscriptionNotification;
    if (!isObject(subscription)) return ignore("not about a subscription");
    if (typeof subscription.purchaseToken !== "string") throw invalid({ message: "has no purchase token" });

    let play;
    try {
      play = await fetchPlayPurchase(deps, subscription.purchaseToken);
    } catch (error) {
      if (!(error instanceof PurchaseRejected)) throw error;
      ctx.log("warn", "notification_rejected", { messageId, reason: error.message });
      return json({ ok: true });
    }
    if (!play) return ignore("token no longer kept by Google");

    const type = Number(subscription.notificationType);
    // SUBSCRIPTION_REVOKED. The API then reports a plain "expired".
    if (type === 12) play.purchase.state.status = "revoked";
    const outcome = await processEvent(adminClient(deps), {
      id: messageId,
      type: String(type),
      purchase: play.purchase,
      ownerHint: play.accountId,
    });
    // Unmatched purchases stay unacknowledged: nobody has received access, so
    // Google's automatic refund after three days is the right outcome.
    if (outcome !== "unmatched") await play.acknowledge?.();
    ctx.log(outcome === "unmatched" ? "warn" : "info", "notification_processed", {
      messageId,
      notificationType: type,
      outcome,
      status: play.purchase.state.status,
    });
    return json({ ok: true });
  });
}

function decode(data: unknown): JsonObject | undefined {
  if (typeof data !== "string") return undefined;
  try {
    const value = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(data), (c) => c.charCodeAt(0))));
    return isObject(value) ? value : undefined;
  } catch {
    return undefined;
  }
}
