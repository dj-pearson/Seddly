import { BasicConstraintsExtension, X509Certificate } from "./deps.ts";
import { APPLE_ROOT_CA_G3_BASE64 } from "./apple_root.ts";
import { type Deps, isObject, type JsonObject } from "./http.ts";
import { PurchaseRejected, type PurchaseState, tierForProduct, type VerifiedPurchase } from "./purchases.ts";

export const APPLE_BUNDLE_ID = "com.pearsonmedia.Seddly";

// Apple marks the certificates it issues for App Store receipts with these
// extensions. Without them, any certificate under the same root (Apple Pay
// merchant certificates, for one) could sign a notification.
const LEAF_OID = "1.2.840.113635.100.6.11.1";
const INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";

/** Lets tests sign with a root of their own. Never set outside tests. */
export interface AppleTrust {
  appleRoot?: Uint8Array;
}

function decodeBase64(value: string): Uint8Array {
  return Uint8Array.from(atob(value), (c) => c.charCodeAt(0));
}

function decodeBase64Url(value: string): Uint8Array {
  return decodeBase64(value.replaceAll("-", "+").replaceAll("_", "/"));
}

function decodeJsonPart(part: string): JsonObject {
  const value = JSON.parse(new TextDecoder().decode(decodeBase64Url(part)));
  if (!isObject(value)) throw new Error("not an object");
  return value;
}

async function verifyChain(x5c: unknown, at: Date, trustedRoot: Uint8Array): Promise<X509Certificate> {
  if (!Array.isArray(x5c) || x5c.length !== 3 || !x5c.every((c) => typeof c === "string")) {
    throw new PurchaseRejected("x5c must hold exactly three certificates");
  }
  const [leafDer, intermediateDer, rootDer] = x5c.map(decodeBase64);
  if (rootDer.length !== trustedRoot.length || !rootDer.every((byte, i) => byte === trustedRoot[i])) {
    throw new PurchaseRejected("chain does not end in Apple Root CA - G3");
  }
  const leaf = new X509Certificate(leafDer as BufferSource as ArrayBuffer);
  const intermediate = new X509Certificate(intermediateDer as BufferSource as ArrayBuffer);
  const root = new X509Certificate(trustedRoot as BufferSource as ArrayBuffer);

  const isCa = (cert: X509Certificate) => cert.getExtension(BasicConstraintsExtension)?.ca === true;
  if (isCa(leaf) || !isCa(intermediate) || !isCa(root)) throw new PurchaseRejected("wrong CA flags");
  if (!leaf.getExtension(LEAF_OID)) throw new PurchaseRejected("leaf is not an App Store signing certificate");
  if (!intermediate.getExtension(INTERMEDIATE_OID)) throw new PurchaseRejected("intermediate is not Apple WWDR");
  for (const cert of [leaf, intermediate, root]) {
    if (at < cert.notBefore || at > cert.notAfter) throw new PurchaseRejected("certificate not valid at signing time");
  }
  if (leaf.issuer !== intermediate.subject || intermediate.issuer !== root.subject) {
    throw new PurchaseRejected("certificates do not form a chain");
  }
  const signed = await Promise.all([
    leaf.verify({ publicKey: intermediate, signatureOnly: true }),
    intermediate.verify({ publicKey: root, signatureOnly: true }),
  ]);
  if (!signed.every(Boolean)) throw new PurchaseRejected("bad certificate signature");
  return leaf;
}

/**
 * Verifies a JWS signed by the App Store and returns its payload. Certificates are
 * checked at the payload's signedDate, as Apple's own library does, because
 * StoreKit hands out transactions signed long before they are presented.
 */
export async function verifyAppleJws(
  jws: string,
  now: Date,
  trustedRoot: Uint8Array = decodeBase64(APPLE_ROOT_CA_G3_BASE64),
): Promise<JsonObject> {
  try {
    const parts = jws.split(".");
    if (parts.length !== 3) throw new PurchaseRejected("not a JWS");
    const header = decodeJsonPart(parts[0]);
    const payload = decodeJsonPart(parts[1]);
    if (header.alg !== "ES256") throw new PurchaseRejected("alg must be ES256");
    const signedAt = dateField(payload, "signedDate");
    // Five minutes of clock difference between Apple and us.
    if (!signedAt || signedAt.getTime() > now.getTime() + 300_000) throw new PurchaseRejected("bad signedDate");

    const leaf = await verifyChain(header.x5c, signedAt, trustedRoot);
    const key = await leaf.publicKey.export({ name: "ECDSA", namedCurve: "P-256" }, ["verify"]);
    const valid = await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      key,
      decodeBase64Url(parts[2]) as BufferSource,
      new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
    );
    if (!valid) throw new PurchaseRejected("bad signature");
    return payload;
  } catch (error) {
    if (error instanceof PurchaseRejected) throw error;
    // Parsers throw many types on hostile input; all of them mean "not from Apple".
    throw new PurchaseRejected(`unreadable JWS: ${error instanceof Error ? error.message : error}`);
  }
}

function dateField(source: JsonObject, name: string): Date | undefined {
  const value = source[name];
  return typeof value === "number" && value > 0 ? new Date(value) : undefined;
}

/**
 * Rejects another app's data and environments this deployment does not serve.
 * APPLE_ALLOWED_ENVIRONMENTS defaults to Production. App Review buys in Sandbox
 * against the live backend, so Sandbox has to be allowed while under review.
 */
export function checkAppleSource(deps: Deps, source: JsonObject): PurchaseState["environment"] {
  if (source.bundleId !== APPLE_BUNDLE_ID) throw new PurchaseRejected("wrong bundle id");
  const allowed = (deps.env("APPLE_ALLOWED_ENVIRONMENTS")?.trim() || "Production").split(",").map((e) => e.trim());
  const environment = source.environment;
  if ((environment !== "Production" && environment !== "Sandbox") || !allowed.includes(environment)) {
    throw new PurchaseRejected(`environment ${JSON.stringify(environment)} is not allowed`);
  }
  return environment === "Production" ? "production" : "sandbox";
}

/** Turns a verified transaction, and renewal info when we have it, into our state. */
export function applePurchase(deps: Deps, transaction: JsonObject, renewal?: JsonObject): VerifiedPurchase {
  const environment = checkAppleSource(deps, transaction);
  const { originalTransactionId, productId } = transaction;
  const tier = typeof productId === "string" ? tierForProduct("apple", productId) : undefined;
  const purchased = dateField(transaction, "purchaseDate");
  const expires = dateField(transaction, "expiresDate");
  const signed = dateField(transaction, "signedDate");
  if (
    typeof originalTransactionId !== "string" || !originalTransactionId || !tier || !purchased || !expires || !signed
  ) {
    throw new PurchaseRejected("not a Seddly subscription transaction");
  }

  const graceUntil = renewal && dateField(renewal, "gracePeriodExpiresDate");
  let status: PurchaseState["status"] = "active";
  let expiresAt = expires;
  if (dateField(transaction, "revocationDate")) {
    status = "revoked";
  } else if (transaction.isUpgraded === true) {
    // Replaced by a higher tier in the same period.
    status = "expired";
  } else if (graceUntil && graceUntil > expires) {
    status = "grace_period";
    expiresAt = graceUntil;
  }
  return {
    platform: "apple",
    key: originalTransactionId,
    signedAt: signed.toISOString(),
    state: {
      product_id: productId as string,
      tier,
      status,
      expires_at: expiresAt.toISOString(),
      environment,
      period_start: purchased.toISOString(),
      // Anything but FAMILY_SHARED (PURCHASED, or missing in old data) is the purchaser's own.
      ...(transaction.inAppOwnershipType === "FAMILY_SHARED" ? { family_shared: true as const } : {}),
    },
  };
}
