import { importPKCS8, SignJWT } from "./deps.ts";

/**
 * Imports a PKCS#8 private key from a secret. Accepts the PEM file as is, the PEM
 * with literal "\n" (how dashboards often store it), or the PEM base64-encoded.
 */
export async function importPrivateKey(secret: string, alg: "ES256" | "RS256", name: string): Promise<CryptoKey> {
  let pem = secret.trim().replaceAll("\\n", "\n");
  if (!pem.includes("-----BEGIN")) {
    try {
      pem = atob(pem.replace(/\s/g, "")).trim();
    } catch {
      throw new Error(`invalid configuration: ${name} is not a PEM private key`);
    }
  }
  try {
    return await importPKCS8(pem, alg) as CryptoKey;
  } catch {
    throw new Error(`invalid configuration: ${name} is not a PKCS#8 ${alg} private key`);
  }
}

export function signJwt(
  key: CryptoKey,
  header: { alg: "ES256" | "RS256"; kid?: string; typ?: string },
  claims: Record<string, unknown>,
): Promise<string> {
  return new SignJWT(claims).setProtectedHeader(header).sign(key);
}

/** Compares secrets without revealing where they differ. */
export async function secretsMatch(a: string, b: string): Promise<boolean> {
  const digest = async (value: string) =>
    new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)));
  const [x, y] = await Promise.all([digest(a), digest(b)]);
  let difference = 0;
  for (let i = 0; i < x.length; i++) difference |= x[i] ^ y[i];
  return difference === 0;
}
