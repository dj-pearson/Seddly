# Security

## Report a vulnerability

Use **Security > Report a vulnerability** on this repository's GitHub page. If that button is missing, email
<support@seddly.com> with the subject "Security report" and ask for a private channel. Please do not open a public issue.

Include the affected app, version or address, the steps to reproduce it, and what an attacker could do. Do not include
other people's data.

Only test against your own account and device. Do not access other people's data, and do not run load tests or phishing. We
will not take legal action over good-faith research that follows these rules. There is no paid bounty.

## Supported versions

Seddly has not been released. Fixes go to `main` and to the live backend and website. After release, only the newest version
in each store is supported.

## Where the risks are

| Area | Protection |
|---|---|
| Screenshots | Read on the device. No code path uploads an image |
| Ledger on the device | App sandbox, excluded from Android backup, optional app lock |
| Sessions | iOS Keychain; Android `EncryptedSharedPreferences` |
| Ledger on the server | Row level security on every table. Clients cannot write `users`, subscriptions or audit data |
| Paid features | Checked on the server against purchases verified with Apple or Google. The client's claim is never trusted |
| AI requests | Paid plans only, limited per user. The text is not stored |
| Webhooks | Apple JWS and Google OIDC signatures are verified. The push job needs a shared secret |
| Account deletion | One transaction, which fails if any row remains |
| Website | Static, no forms, strict Content Security Policy |
| Pipelines | Actions pinned to commits, read-only tokens, release secrets in protected environments |

Synced data is **not** end-to-end encrypted. Anyone with administrator access to the database could read it.

The Supabase URL, the anon key and the Google web client ID are inside the apps by design. They are not secrets. The service
role key, the Anthropic key and signing keys are, and must never be in the repository or the apps.

## If a secret leaks

1. Revoke it where it was issued: Supabase, Anthropic, Apple, Google or Cloudflare.
2. Set the new value where it is used. [docs/LAUNCH_CHECKLIST.md](docs/LAUNCH_CHECKLIST.md) lists every place.
3. Check that service's logs for use you do not recognize.
4. If personal data was exposed, get legal advice at once. Notification deadlines can be as short as 72 hours.
