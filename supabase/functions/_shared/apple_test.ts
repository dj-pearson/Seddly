import { assertEquals, assertRejects } from "jsr:@std/assert@1.0.16";
import { X509Certificate } from "./deps.ts";
import { verifyAppleJws } from "./apple.ts";
import { APPLE_ROOT_CA_G3_BASE64 } from "./apple_root.ts";
import { PurchaseRejected } from "./purchases.ts";
import { appleChain, type ChainOptions, NOW } from "./testing.ts";

const bytes = (base64: string) => Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));

Deno.test("the pinned root is the one Apple publishes", async () => {
  const der = bytes(APPLE_ROOT_CA_G3_BASE64);
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", der));
  assertEquals(
    Array.from(digest, (b) => b.toString(16).padStart(2, "0")).join(""),
    "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179",
  );
  const root = new X509Certificate(der);
  assertEquals(root.subject, root.issuer);
  assertEquals(await root.verify({ signatureOnly: true }), true);
});

Deno.test("a well-formed chain verifies", async () => {
  const chain = await appleChain();
  const jws = await chain.sign({ hello: "world", signedDate: NOW.getTime() });
  assertEquals((await verifyAppleJws(jws, NOW, chain.appleRoot)).hello, "world");
});

const rejected = (jws: string, reason: string, root?: Uint8Array) =>
  assertRejects(() => verifyAppleJws(jws, NOW, root), PurchaseRejected, reason);

Deno.test("a chain that does not end in Apple's root is rejected", async () => {
  const chain = await appleChain();
  await rejected(await chain.sign({ signedDate: NOW.getTime() }), "Apple Root CA");
});

const flaws: [string, ChainOptions, string][] = [
  ["a leaf without Apple's receipt marker", { leafOid: null }, "not an App Store signing certificate"],
  ["a leaf with an Apple Pay marker", { leafOid: "1.2.840.113635.100.6.32" }, "not an App Store signing certificate"],
  ["an intermediate without the WWDR marker", { intermediateOid: null }, "not Apple WWDR"],
  ["an intermediate that is not a CA", { intermediateIsCa: false }, "wrong CA flags"],
  ["a leaf that is a CA", { leafIsCa: true }, "wrong CA flags"],
  ["a certificate that had expired at signing time", { notAfter: new Date("2025-01-01") }, "not valid at signing time"],
];
for (const [name, options, reason] of flaws) {
  Deno.test(`rejects ${name}`, async () => {
    const chain = await appleChain(options);
    await rejected(await chain.sign({ signedDate: NOW.getTime() }), reason, chain.appleRoot);
  });
}

Deno.test("rejects anything but exactly three certificates", async () => {
  const chain = await appleChain();
  const payload = { signedDate: NOW.getTime() };
  for (const x5c of [undefined, [], chain.x5c.slice(0, 2), [...chain.x5c, chain.x5c[2]], "x"]) {
    await rejected(await chain.sign(payload, { x5c }), "exactly three", chain.appleRoot);
  }
});

Deno.test("rejects a leaf issued by someone else's intermediate", async () => {
  const [ours, theirs] = await Promise.all([appleChain(), appleChain()]);
  const jws = await theirs.sign({ signedDate: NOW.getTime() }, { x5c: [theirs.x5c[0], ours.x5c[1], ours.x5c[2]] });
  await rejected(jws, "bad certificate signature", ours.appleRoot);
});

Deno.test("rejects tampering, other algorithms, future dates and garbage", async () => {
  const chain = await appleChain();
  const jws = await chain.sign({ tier: "pro", signedDate: NOW.getTime() });
  const [header, , signature] = jws.split(".");
  const forged = btoa(JSON.stringify({ tier: "pro_plus", signedDate: NOW.getTime() })).replaceAll("=", "");
  await rejected(`${header}.${forged}.${signature}`, "bad signature", chain.appleRoot);
  await rejected(await chain.sign({ signedDate: NOW.getTime() }, { alg: "none" }), "alg", chain.appleRoot);
  await rejected(await chain.sign({ signedDate: NOW.getTime() + 600_000 }), "signedDate", chain.appleRoot);
  await rejected(await chain.sign({}), "signedDate", chain.appleRoot);
  await rejected("a.b.c", "unreadable", chain.appleRoot);
  await rejected("nope", "not a JWS", chain.appleRoot);
});
