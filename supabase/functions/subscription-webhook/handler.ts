import { applePurchase, type AppleTrust, checkAppleSource, verifyAppleJws } from "../_shared/apple.ts";
import { type Deps, endpoint, HttpError, invalid, isObject, json, type JsonObject, readJson } from "../_shared/http.ts";
import { processEvent, PurchaseRejected } from "../_shared/purchases.ts";
import { adminClient } from "../_shared/supabase.ts";

/**
 * What each App Store Server Notification V2 type does to a subscription.
 * "sync" takes the state from the signed transaction and renewal info. A type
 * that is not listed changes nothing, so a new one can never grant access.
 */
export const EFFECTS: Record<string, "sync" | "expired" | "revoked"> = {
  SUBSCRIBED: "sync",
  DID_RENEW: "sync",
  DID_CHANGE_RENEWAL_PREF: "sync",
  DID_FAIL_TO_RENEW: "sync",
  OFFER_REDEEMED: "sync",
  RENEWAL_EXTENDED: "sync",
  REFUND_REVERSED: "sync",
  EXPIRED: "expired",
  GRACE_PERIOD_EXPIRED: "expired",
  REFUND: "revoked",
  REVOKE: "revoked",
};

/** POST: App Store Server Notifications V2. Apple's signature is the authentication. */
export function createHandler(deps: Deps, trust: AppleTrust = {}) {
  const verify = (jws: unknown) => {
    if (typeof jws !== "string") throw new PurchaseRejected("missing signed data");
    return verifyAppleJws(jws, deps.now(), trust.appleRoot);
  };

  return endpoint(deps, "subscription-webhook", ["POST"], async (ctx) => {
    const { signedPayload } = await readJson(ctx.req, 256_000);
    if (typeof signedPayload !== "string") throw invalid({ signedPayload: "required" });

    let notification: JsonObject;
    try {
      notification = await verify(signedPayload);
    } catch (error) {
      if (!(error instanceof PurchaseRejected)) throw error;
      throw new HttpError("unauthorized", error.message);
    }

    const { notificationType, subtype, notificationUUID } = notification;
    const data = isObject(notification.data) ? notification.data : undefined;
    const about = { notificationType, subtype, notificationUUID };
    if (typeof notificationType !== "string" || typeof notificationUUID !== "string") {
      throw invalid({ signedPayload: "is not a version 2 notification" });
    }
    try {
      if (data) checkAppleSource(deps, data);
      const effect = Object.hasOwn(EFFECTS, notificationType) ? EFFECTS[notificationType] : undefined;
      if (!effect || !data) {
        // Includes TEST, which App Store Connect sends to check the URL.
        ctx.log("info", "notification_ignored", about);
        return json({ ok: true });
      }

      const transaction = await verify(data.signedTransactionInfo);
      const renewal = data.signedRenewalInfo === undefined ? undefined : await verify(data.signedRenewalInfo);
      const purchase = applePurchase(deps, transaction, renewal);
      if (effect !== "sync") purchase.state.status = effect;
      purchase.signedAt = new Date(notification.signedDate as number).toISOString();

      const outcome = await processEvent(adminClient(deps), {
        id: notificationUUID,
        type: typeof subtype === "string" ? `${notificationType}.${subtype}` : notificationType,
        purchase,
      });
      ctx.log(outcome === "unmatched" ? "warn" : "info", "notification_processed", {
        ...about,
        outcome,
        tier: purchase.state.tier,
        status: purchase.state.status,
      });
      return json({ ok: true });
    } catch (error) {
      if (!(error instanceof PurchaseRejected)) throw error;
      // Genuine Apple data that is not for us: another app, a sandbox purchase in
      // production, an unknown product. 400 so it shows up as failed in App Store
      // Connect instead of being dropped in silence.
      ctx.log("error", "notification_rejected", { ...about, reason: error.message });
      throw invalid({ signedPayload: "is not for this app or environment" });
    }
  });
}
