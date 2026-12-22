import { jwtVerify, type JWTVerifyGetKey } from "./deps.ts";
import { type Deps, isObject, type JsonObject, requireEnv } from "./http.ts";
import { importPrivateKey, signJwt } from "./keys.ts";
import { PurchaseRejected, type PurchaseState, tierForProduct, type VerifiedPurchase } from "./purchases.ts";
import { type Tier } from "./supabase.ts";

export const PLAY_PACKAGE_NAME = "com.pearsonmedia.seddly";
const PLAY_API =
  `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${PLAY_PACKAGE_NAME}/purchases`;
const TIMEOUT_MS = 15_000;

async function accessToken(deps: Deps): Promise<string> {
  const raw = requireEnv(deps, "GOOGLE_PLAY_SERVICE_ACCOUNT_JSON");
  let account: unknown;
  try {
    account = JSON.parse(raw);
  } catch {
    account = undefined;
  }
  if (!isObject(account) || typeof account.client_email !== "string" || typeof account.private_key !== "string") {
    throw new Error("invalid configuration: GOOGLE_PLAY_SERVICE_ACCOUNT_JSON is not a service account key");
  }
  const key = await importPrivateKey(account.private_key, "RS256", "GOOGLE_PLAY_SERVICE_ACCOUNT_JSON");
  const now = Math.floor(deps.now().getTime() / 1000);
  const tokenUrl = "https://oauth2.googleapis.com/token";
  const assertion = await signJwt(key, { alg: "RS256", typ: "JWT" }, {
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/androidpublisher",
    aud: tokenUrl,
    iat: now,
    exp: now + 3600,
  });
  const response = await deps.fetch(tokenUrl, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }).toString(),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  const body = await response.json().catch(() => undefined);
  if (!response.ok || !isObject(body) || typeof body.access_token !== "string") {
    throw new Error(`Google token exchange failed: ${response.status}`);
  }
  return body.access_token;
}

export interface PlayPurchase {
  purchase: VerifiedPurchase;
  /** obfuscatedAccountId, set by the app to the Supabase user id. */
  accountId?: string;
  /** Google refunds a purchase that is not acknowledged within three days. */
  acknowledge?: () => Promise<void>;
}

/**
 * Asks Google for the current state of a token. Returns undefined for a token
 * Google no longer keeps (expired over 60 days ago) and rejects unknown ones.
 */
export async function fetchPlayPurchase(deps: Deps, purchaseToken: string): Promise<PlayPurchase | undefined> {
  const token = await accessToken(deps);
  // Before the request: an answer can be older than it looks, never newer.
  const askedAt = deps.now().toISOString();
  const response = await deps.fetch(`${PLAY_API}/subscriptionsv2/tokens/${encodeURIComponent(purchaseToken)}`, {
    headers: { Authorization: `Bearer ${token}` },
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (response.status === 410) return undefined;
  if (response.status === 400 || response.status === 404) throw new PurchaseRejected("Google does not know this token");
  if (!response.ok) throw new Error(`Play Developer API failed: ${response.status}`);
  const body = await response.json();
  if (!isObject(body)) throw new Error("Play Developer API returned no object");

  const purchase = playPurchase(deps, purchaseToken, body, askedAt);
  const account = isObject(body.externalAccountIdentifiers)
    ? body.externalAccountIdentifiers.obfuscatedExternalAccountId
    : undefined;
  const needsAcknowledgement = body.acknowledgementState === "ACKNOWLEDGEMENT_STATE_PENDING" &&
    (purchase.state.status === "active" || purchase.state.status === "grace_period");
  return {
    purchase,
    accountId: typeof account === "string" && /^[0-9a-f-]{36}$/i.test(account) ? account : undefined,
    acknowledge: needsAcknowledgement
      ? () => acknowledge(deps, token, purchase.state.product_id, purchaseToken)
      : undefined,
  };
}

async function acknowledge(deps: Deps, token: string, productId: string, purchaseToken: string): Promise<void> {
  const url = `${PLAY_API}/subscriptions/${encodeURIComponent(productId)}/tokens/${
    encodeURIComponent(purchaseToken)
  }:acknowledge`;
  const response = await deps.fetch(url, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: "{}",
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  await response.body?.cancel();
  if (!response.ok) throw new Error(`Play acknowledgement failed: ${response.status}`);
}

const PLAY_STATUS: Record<string, PurchaseState["status"]> = {
  SUBSCRIPTION_STATE_ACTIVE: "active",
  // Cancelled means "will not renew". It stays paid until it expires.
  SUBSCRIPTION_STATE_CANCELED: "active",
  SUBSCRIPTION_STATE_IN_GRACE_PERIOD: "grace_period",
  SUBSCRIPTION_STATE_ON_HOLD: "expired",
  SUBSCRIPTION_STATE_PAUSED: "expired",
  SUBSCRIPTION_STATE_EXPIRED: "expired",
  SUBSCRIPTION_STATE_PENDING: "pending",
  SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED: "expired",
};

/** Maps a SubscriptionPurchaseV2 resource to our state. */
export function playPurchase(deps: Deps, token: string, body: JsonObject, askedAt: string): VerifiedPurchase {
  const status = PLAY_STATUS[String(body.subscriptionState)];
  if (!status) throw new Error(`unknown Play subscription state ${JSON.stringify(body.subscriptionState)}`);

  const environment = body.testPurchase === undefined ? "production" : "sandbox";
  if (environment === "sandbox" && deps.env("PLAY_ALLOW_TEST_PURCHASES")?.trim() !== "true") {
    throw new PurchaseRejected("test purchases are not allowed");
  }

  // During an upgrade a purchase can list both products. Use the one that lasts.
  let best: { productId: string; tier: Tier; expires: string | null } | undefined;
  for (const item of Array.isArray(body.lineItems) ? body.lineItems : []) {
    if (!isObject(item) || typeof item.productId !== "string") continue;
    const tier = tierForProduct("google", item.productId);
    if (!tier) continue;
    const expires = typeof item.expiryTime === "string" ? new Date(item.expiryTime).toISOString() : null;
    if (!best || (expires ?? "") > (best.expires ?? "")) best = { productId: item.productId, tier, expires };
  }
  if (!best) throw new PurchaseRejected("not a Seddly subscription");
  if (!best.expires && (status === "active" || status === "grace_period")) {
    throw new Error("Play subscription has no expiry");
  }

  return {
    platform: "google",
    key: token,
    signedAt: askedAt,
    replacesKey: typeof body.linkedPurchaseToken === "string" ? body.linkedPurchaseToken : undefined,
    state: {
      product_id: best.productId,
      tier: best.tier,
      status,
      expires_at: best.expires,
      environment,
      // One token spans every renewal, and Google always reports the latest
      // state, so the request time alone orders updates.
      period_start: new Date(0).toISOString(),
    },
  };
}

/** Checks that a Pub/Sub push really comes from our subscription. */
export async function verifyPubSubToken(deps: Deps, req: Request, keys: JWTVerifyGetKey): Promise<boolean> {
  const audience = requireEnv(deps, "GOOGLE_RTDN_AUDIENCE");
  const serviceAccount = requireEnv(deps, "GOOGLE_RTDN_SERVICE_ACCOUNT_EMAIL");
  const token = /^Bearer (\S+)$/i.exec(req.headers.get("Authorization") ?? "")?.[1];
  if (!token) return false;
  try {
    const { payload } = await jwtVerify(token, keys, {
      issuer: ["https://accounts.google.com", "accounts.google.com"],
      audience,
      algorithms: ["RS256"],
      currentDate: deps.now(),
      requiredClaims: ["exp", "email"],
    });
    return payload.email === serviceAccount && payload.email_verified === true;
  } catch (error) {
    // A failed key download is our problem, not a forged token: let Pub/Sub retry.
    const code = (error as { code?: string }).code ?? "";
    if (code.startsWith("ERR_JWT") || code.startsWith("ERR_JWS") || code === "ERR_JWKS_NO_MATCHING_KEY") return false;
    throw error;
  }
}
