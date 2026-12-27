import { rpc, type SupabaseClient, type Tier } from "./supabase.ts";

/** Normalised store state, as stored by the `record_purchase` SQL function. */
export interface PurchaseState {
  product_id: string;
  tier: Tier;
  status: "pending" | "active" | "grace_period" | "expired" | "revoked";
  expires_at: string | null;
  environment: "production" | "sandbox";
  /** Start of the billing period. Later periods always win over earlier ones. */
  period_start: string;
  /**
   * Apple Family Sharing: the presenter benefits from someone else's purchase.
   * The database gives each family member a row of their own and never moves
   * the purchaser's.
   */
  family_shared?: true;
}

export interface VerifiedPurchase {
  platform: "apple" | "google";
  /** Apple original transaction id, or Google purchase token. */
  key: string;
  /** When the store vouched for this state. */
  signedAt: string;
  state: PurchaseState;
  /** Google only: the token this purchase replaced. */
  replacesKey?: string;
}

export interface Entitlement {
  tier: "free" | Tier;
  status: "active" | "grace_period" | "expired" | "revoked";
  expires_at: string | null;
}

export async function recordPurchase(
  supabase: SupabaseClient,
  userId: string,
  purchase: VerifiedPurchase,
): Promise<Entitlement> {
  const [row] = await rpc<Entitlement[]>(supabase, "record_purchase", {
    p_user_id: userId,
    p_platform: purchase.platform,
    p_purchase_key: purchase.key,
    p_state: purchase.state,
    p_signed_at: purchase.signedAt,
    p_replaces_key: purchase.replacesKey ?? null,
  });
  if (!row) throw new Error("record_purchase returned no entitlement");
  return {
    tier: row.tier,
    status: row.status,
    expires_at: row.expires_at === null ? null : new Date(row.expires_at).toISOString(),
  };
}

export function processEvent(
  supabase: SupabaseClient,
  event: { id: string; type: string; purchase: VerifiedPurchase; ownerHint?: string },
): Promise<"applied" | "stale" | "unmatched" | "duplicate"> {
  const { purchase } = event;
  return rpc(supabase, "process_subscription_event", {
    p_platform: purchase.platform,
    p_event_id: event.id,
    p_event_type: event.type,
    p_purchase_key: purchase.key,
    p_state: purchase.state,
    p_signed_at: purchase.signedAt,
    p_replaces_key: purchase.replacesKey ?? null,
    p_owner_hint: event.ownerHint ?? null,
  });
}

/** Exact product ids from Seddly.storekit and BillingService.kt. Anything else is not ours. */
const PRODUCTS: Record<"apple" | "google", Record<string, Tier>> = {
  apple: {
    "com.pearsonmedia.Seddly.pro.monthly": "pro",
    "com.pearsonmedia.Seddly.pro.yearly": "pro",
    "com.pearsonmedia.Seddly.proplus.monthly": "pro_plus",
    "com.pearsonmedia.Seddly.proplus.yearly": "pro_plus",
  },
  google: {
    "com.pearsonmedia.seddly.pro.monthly": "pro",
    "com.pearsonmedia.seddly.pro.yearly": "pro",
    "com.pearsonmedia.seddly.proplus.monthly": "pro_plus",
    "com.pearsonmedia.seddly.proplus.yearly": "pro_plus",
  },
};

export function tierForProduct(platform: "apple" | "google", productId: string): Tier | undefined {
  return Object.hasOwn(PRODUCTS[platform], productId) ? PRODUCTS[platform][productId] : undefined;
}

/** A store proof that is forged, malformed or for another app. */
export class PurchaseRejected extends Error {}
