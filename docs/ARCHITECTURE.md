# Architecture

Both apps do the core job on the device: read a screenshot, find the promise, store it, remind the user. The backend exists
only for paid features. [BACKEND_CONTRACT.md](BACKEND_CONTRACT.md) is the exact specification of what crosses the network.

```mermaid
flowchart LR
  subgraph Device
    S[Screenshot] --> O[OCR<br/>Vision or ML Kit]
    O --> P[On-device rules]
    P --> L[(Ledger<br/>SwiftData or Room)]
    L --> R[Reminders]
  end
  O -. "text only, Pro and Pro+" .-> F
  L <-. "sync, Pro+ with sign-in" .-> D
  subgraph Supabase
    F[Edge Functions]
    D[(Postgres with<br/>row level security)]
    F --> D
  end
  F -- text --> A[Anthropic API]
  AS[App Store] -- purchase events --> F
  GP[Google Play] -- purchase events --> F
```

## From screenshot to promise

1. **Capture.** Share an image to Seddly, or add a promise by hand, on any plan. On paid plans the app also finds new
   screenshots.
2. **Read.** Vision (iOS) or ML Kit (Android) turns the image into text on the device.
3. **Extract.** On-device rules look for a commitment, a name, a date and an amount. On paid plans the user can send the text
   to Claude for a better result.
4. **File.** A confident result goes to the ledger. An uncertain one goes to the review queue. A failure stays queued with
   its reason and can be tried again.
5. **Remind.** Local notifications come before the deadline and after it passes. No server is involved.

## iOS

- MVVM with `@Observable` and Swift concurrency. Services that do I/O are actors.
- The app, share extension and widget share one SwiftData store in the App Group `group.com.pearsonmedia.Seddly`.
- The Watch app gets snapshots from the phone over WatchConnectivity. It does not talk to the backend.
- `Seddly/Sources/Shared/Core` imports only Foundation. `Package.swift` builds it on Linux, so parsing, deadlines, matching,
  sync rules and contract decoding are tested without a Mac.
- Tokens are in the Keychain.

## Android

- One activity with Compose, Hilt for dependencies, Room for the ledger, DataStore for settings and WorkManager for
  background work.
- `domain/` holds pure Kotlin. Its rules mirror the Swift core.
- Tokens are encrypted with a key held in the Android Keystore. The database and preferences are excluded from backup.
- Google's ML Kit library sends Google technical metrics on every plan. It does not send images or text. The privacy policy
  and the [Data safety answers](../android/DATA_SAFETY.md) say so.

## Backend

| Function | Called by | Access |
|---|---|---|
| `verify-purchase` | Apps, after a purchase or restore | User token |
| `extract-commitments` | Apps | User token, Pro or Pro+ |
| `generate-dispute-summary` | Apps | User token, Pro+ |
| `api-commitments` | A user's own scripts | User token, Pro+ |
| `delete-account` | Apps | User token |
| `subscription-webhook` | App Store Server Notifications | Apple's signature |
| `play-rtdn-webhook` | Google Pub/Sub | Google's OIDC token |
| `send-silent-push` | Scheduler | `X-Cron-Secret` header |

- **Identity.** Buying Pro creates an anonymous Supabase user. Pro+ sync needs Apple or Google sign-in so that a second
  device can find the same data.
- **Entitlement.** The server verifies each purchase with Apple or Google. `has_entitlement()` is the only check, in both
  functions and database policies. The tier an app claims is never trusted.
- **Sync.** Apps write to PostgREST under row level security. The server stamps `updated_at`. Deletes are tombstones.
- **Retention.** A daily job, `hard_delete_expired_records()`, removes tombstones after 30 days, security records and store
  events after 90 days, and processing counts after 12 months.
- **AI limits.** Per user and per day, set by `EXTRACT_DAILY_LIMIT` and `DISPUTE_DAILY_LIMIT`.

## Website

Astro builds static files for Cloudflare Pages. There is no server code, form, cookie or analytics. `website/public/_headers`
sets the security headers and `_redirects` the shared-link route. Store badges, `apple-app-site-association` and
`assetlinks.json` are written only when the matching ids are in the build environment. `npm run brand` renders every app icon,
favicon and social image from `website/brand/mark.mjs`.

## Decisions worth knowing

- **No tracking.** There is no analytics SDK, so there is no App Tracking Transparency prompt.
- **The free plan has no account.** That limits support: if a free user loses the phone, the ledger is gone unless they
  exported it.
- **Sync is not end-to-end encrypted.** An administrator of the database could read a synced ledger. The privacy page says
  this directly.
- **iOS CI runs on the owner's Mac,** and releases run there too (or on a GitHub-hosted macos-26 when `RUNNER_MACOS` is not set), with Xcode 26 or later, which the App Store requires.
