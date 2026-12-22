import { applePurchase, type AppleTrust, verifyAppleJws } from "../_shared/apple.ts";
import { fetchPlayPurchase } from "../_shared/google.ts";
import { type Deps, endpoint, invalid, json, readJson } from "../_shared/http.ts";
import { type Entitlement, PurchaseRejected, recordPurchase, type VerifiedPurchase } from "../_shared/purchases.ts";
import { adminClient, authenticate, consumeLimits, rpc } from "../_shared/supabase.ts";

/** POST: proves a store purchase and binds it to the caller. See docs/BACKEND_CONTRACT.md. */
export function createHandler(deps: Deps, trust: AppleTrust = {}) {
  return endpoint(deps, "verify-purchase", ["POST"], async (ctx) => {
    const supabase = adminClient(deps);
    const user = await authenticate(ctx, supabase);
    await consumeLimits(supabase, user.id, [{ action: "verify-purchase", max: 20, windowSeconds: 60 }]);

    const body = await readJson(ctx.req, 64_000);
    let purchase: VerifiedPurchase | undefined;
    let acknowledge: (() => Promise<void>) | undefined;
    try {
      if (body.platform === "apple") {
        const signed = requireText(body.signed_transaction, "signed_transaction", 60_000);
        purchase = applePurchase(deps, await verifyAppleJws(signed, deps.now(), trust.appleRoot));
      } else if (body.platform === "google") {
        requireText(body.product_id, "product_id", 200);
        // Google's answer names the product, so the client's product_id is not trusted.
        const token = requireText(body.purchase_token, "purchase_token", 4096);
        const play = await fetchPlayPurchase(deps, token);
        purchase = play?.purchase;
        // Holding the token is the proof, as holding the JWS is for Apple. The
        // account id cannot be: after a reinstall it names the old anonymous
        // user, and a resubscription in the Play Store has none.
        if (play && play.accountId !== user.id) {
          ctx.log("info", "purchase_for_other_account_id", { userId: user.id, present: play.accountId !== undefined });
        }
        acknowledge = play?.acknowledge;
      } else {
        throw invalid({ platform: "must be apple or google" });
      }
    } catch (error) {
      if (!(error instanceof PurchaseRejected)) throw error;
      ctx.log("warn", "purchase_rejected", { userId: user.id, platform: body.platform, reason: error.message });
      throw invalid({ [body.platform === "apple" ? "signed_transaction" : "purchase_token"]: "could not be verified" });
    }

    let entitlement: Entitlement;
    if (purchase) {
      entitlement = await recordPurchase(supabase, user.id, purchase);
      // After the grant, so a purchase is never acknowledged without access. If
      // this fails the client retries, and the whole call is safe to repeat.
      await acknowledge?.();
    } else {
      const [row] = await rpc<Entitlement[]>(supabase, "get_entitlement", { p_user_id: user.id });
      entitlement = row;
    }
    ctx.log("info", "purchase_verified", {
      userId: user.id,
      platform: body.platform,
      tier: entitlement.tier,
      status: entitlement.status,
      environment: purchase?.state.environment,
    });
    return json(entitlement);
  });
}

function requireText(value: unknown, field: string, max: number): string {
  if (typeof value !== "string" || !value || value.length > max) {
    throw invalid({ [field]: `required, a string of at most ${max} characters` });
  }
  return value;
}
