# Seddly

Seddly keeps the promises other people make to you. Share a screenshot of "I'll pay you Friday" and it records who, what and
when, then reminds you. There is an iPhone, iPad and Apple Watch app, an Android app, a small backend and a website.

**Status:** in development. Not in either store yet. [docs/LAUNCH_CHECKLIST.md](docs/LAUNCH_CHECKLIST.md) lists what is left.

## Plans

| | Free | Pro | Pro+ |
|---|---|---|---|
| Price | $0 | $4.99/month, $39.99/year | $9.99/month, $79.99/year |
| Active promises | 5 | No limit | No limit |
| History shown | 30 days | 1 year | All |
| Runs on | The device only | Device, plus AI on request | Device, AI and sync |
| Account | None | Random ID, no sign-in | Apple or Google sign-in, for sync only |

Screenshots never leave the device on any plan. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) shows what does.

## Repository

| Path | What it is |
|---|---|
| `Seddly/`, `SeddlyShareExtension/`, `SeddlyWidget/` | iOS app and extensions (Swift 6, SwiftUI, SwiftData) |
| `SeddlyWatch/`, `SeddlyWatchComplication/` | Apple Watch app and complication |
| `Seddly/Sources/Shared/Core/` | Logic with no Apple frameworks, also built as a Swift package for Linux |
| `android/` | Android app (Kotlin, Compose, Room, Hilt) |
| `supabase/` | Database migrations, Edge Functions (Deno) and their tests |
| `website/` | seddly.com (Astro, static) and the brand source in `website/brand/` |
| `docs/` | Architecture, backend contract and launch checklist |
| `project.yml` | Xcode project definition. The `.xcodeproj` is generated and not committed |

## Quick start

None of these needs a secret or an account.

```bash
# iOS logic, on macOS or Linux (Swift 6.1)
swift test

# iOS app (macOS, Xcode 16.3 or later)
brew install xcodegen
cp Seddly/Config/Debug.xcconfig.sample Seddly/Config/Debug.xcconfig
cp Seddly/Config/Release.xcconfig.sample Seddly/Config/Release.xcconfig
xcodegen generate && open Seddly.xcodeproj

# Android (JDK 17, Android SDK 36)
cd android && ./gradlew testDebugUnitTest assembleDebug

# Backend (Deno 2, PostgreSQL 16)
deno test --config supabase/functions/deno.json supabase/functions/
supabase/tests/run.sh

# Website (Node 22.23 or later)
cd website && npm ci && npm run dev
```

Without backend settings the free plan works in full, and the paid features say that they are unavailable.
[SETUP.md](SETUP.md) covers connecting a backend, stores and releases.

## Pipelines

| Workflow | When | What it does |
|---|---|---|
| `ci.yml` | Every push | Secret scan, SwiftLint and logic tests on Linux; app build and tests on the self-hosted Mac |
| `android-ci.yml` | Changes in `android/` | Lint, tests, debug build. On `main`, once enabled, upload to Play internal testing |
| `deploy-website.yml` | Changes in `website/` | Audit, build and link check. On `main`, deploy to Cloudflare Pages |
| `backend-ci.yml` | Pull requests | Backend checks, database tests included |
| `deploy-supabase.yml` | Changes in `supabase/` on `main` | The same checks, then migrations and functions go live |
| `release.yml` | A `v*` tag | Test, archive and upload to TestFlight |

Pull requests from forks never run on the self-hosted Mac.

## Rules for changes

- Anything that crosses the network follows [docs/BACKEND_CONTRACT.md](docs/BACKEND_CONTRACT.md). Change it in the same pull request.
- No analytics, advertising or tracking SDKs.
- If data collection changes, update the [privacy policy](website/src/pages/privacy/legal.astro), the
  [privacy manifest](Seddly/Resources/PrivacyInfo.xcprivacy) and the [Data safety answers](android/DATA_SAFETY.md) together.
- Code conventions are in [CLAUDE.md](CLAUDE.md). Report security problems as described in [SECURITY.md](SECURITY.md).

Proprietary. See [LICENSE](LICENSE).
