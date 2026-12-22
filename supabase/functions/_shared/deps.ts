// Exact versions, inline, so a function resolves the same code on hosted
// Supabase, on a self-hosted edge runtime and in tests, with no import map.
export { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2.121.0";
export { createLocalJWKSet, createRemoteJWKSet, importPKCS8, jwtVerify, SignJWT } from "npm:jose@6.3.1";
export type { JWTVerifyGetKey } from "npm:jose@6.3.1";
export { BasicConstraintsExtension, X509Certificate } from "npm:@peculiar/x509@1.14.3";
