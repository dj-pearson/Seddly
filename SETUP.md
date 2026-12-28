# Setup

How to run Seddly locally and connect each service. [docs/LAUNCH_CHECKLIST.md](docs/LAUNCH_CHECKLIST.md) is the ordered list
of everything to do before launch, with every secret. This file explains the steps it refers to.

1. [Local development](#1-local-development)
2. [Supabase](#2-supabase)
3. [Apple](#3-apple)
4. [Google](#4-google)
5. [Releases](#5-releases)
6. [Website and domain](#6-website-and-domain)
7. [Troubleshooting](#7-troubleshooting)

## 1. Local development

### iOS

You need a Mac with Xcode 26 or later, and XcodeGen.

```bash
brew install xcodegen
cp Seddly/Config/Debug.xcconfig.sample Seddly/Config/Debug.xcconfig
cp Seddly/Config/Release.xcconfig.sample Seddly/Config/Release.xcconfig
xcodegen generate
open Seddly.xcodeproj
```

XcodeGen needs both files. Git ignores them. Run `xcodegen generate` again after adding, moving or deleting a file.

To use a backend, put its address and anon key in `Debug.xcconfig`. Write `//` as `/$()/`, because xcconfig treats `//` as a
comment. With the sample values the paid features report that they are unavailable.

The scheme uses `Seddly/Resources/Seddly.storekit`, so the paywall works in the simulator without App Store Connect. Those
purchases are not signed by Apple, so the server refuses them. Test the whole purchase with a sandbox account.

The logic in `Seddly/Sources/Shared/Core` needs no Mac:

```bash
swift test     # Swift 6.1, macOS or Linux
```

To lint as CI does, use the SwiftLint version named in `.github/workflows/ci.yml` and run `swiftlint lint --strict`.

### Android

You need JDK 17 and the Android SDK, platform 36. Android Studio installs both.

```bash
cd android
./gradlew testDebugUnitTest lintDebug assembleDebug
```

To use a backend, add these lines to `~/.gradle/gradle.properties`, not to the file in the repository:

```properties
seddly.supabaseUrl=https://<project-ref>.supabase.co
seddly.supabaseAnonKey=<anon key>
seddly.googleWebClientId=<web client id>
```

#### Android database schema

Room writes its schema to `android/app/schemas/` on every build. Commit it. When you change an entity, raise the database
version, add a migration, build, and commit the new file. CI fails if the schema and the committed files differ.

### Backend

You need Deno 2 and PostgreSQL 16.

```bash
deno lint --config supabase/functions/deno.json supabase/functions/
deno test --config supabase/functions/deno.json supabase/functions/
supabase/tests/run.sh      # applies every migration to a throwaway database, twice, then tests it
```

#### Migrations

`scripts/apply-migrations.sh` applies `supabase/migrations/*.sql` in name order. Each file runs in one transaction together
with its row in `public.schema_migrations` (file name, SHA-256, time, role), so only files the ledger does not list run, and
a failure rolls back that file and stops the run. A run refuses to start if a file that was applied has changed since, and
an advisory lock makes a second run wait and then skip what the first applied. It connects with `DATABASE_URL` or the
`PG*` variables.

```bash
scripts/migrate-push.sh "$DATABASE_URL"          # lists what is pending, then applies it
scripts/apply-migrations.sh --dry-run            # what would run
scripts/apply-migrations.sh --status             # the ledger, and what is pending or changed
scripts/apply-migrations.sh --verify-idempotent  # every applied file again, rolled back; fails on an error or a change
scripts/apply-migrations.sh --baseline           # records every file WITHOUT running it, for a database migrated before
```

Every migration must be safe to run twice: `IF NOT EXISTS`, `CREATE OR REPLACE`, `DROP ... IF EXISTS` before each
`CREATE POLICY` and `CREATE TRIGGER`, a `DO` block that checks the catalog before `ADD CONSTRAINT`, and
`ON CONFLICT DO NOTHING` for seed rows. An object has one definition: when a later file replaces a function, policy or index,
take it out of the earlier file, or re-running that file would bring the old one back. `supabase/tests/run.sh` and CI check
all of this. Never edit a migration that has been applied anywhere; add a new one.

### Website

You need Node 22.23 or later.

```bash
cd website
npm ci
npm run dev
npm run build && npm run check     # what CI runs
npm run brand                      # redraws icons after a change to brand/mark.mjs; needs Playwright
```

## 2. Supabase

> **Merging to `main` deploys the backend.** Once the four GitHub secrets in step 2 exist, every change to `supabase/` that
> reaches `main` is checked, then its migrations and all functions go live. Nobody is asked to confirm. Before that, the
> deploy job fails and names the missing secrets.

1. Create a project at <https://supabase.com/dashboard>. Choose the region closest to most users, and save the database
   password. Under **Integrations** (or **Database > Extensions**), turn on `pg_cron` and `pg_net` **before** the first
   migration. The migrations then schedule the daily retention job themselves.
2. Add four repository secrets in GitHub: `SUPABASE_PROJECT_REF`, `SUPABASE_DB_PASSWORD`, `SUPABASE_ACCESS_TOKEN` from
   **Account > Access Tokens**, and `SUPABASE_DB_URL`. For `SUPABASE_DB_URL`, open **Connect** in the project dashboard and
   copy the **Session pooler** connection string (port 5432, user `postgres.<project-ref>`), with the database password in
   place of `[YOUR-PASSWORD]`; percent-encode any `@`, `:`, `/` or `#` in the password. Not the transaction pooler on 6543:
   the migration runner needs one session for its lock and transactions. Not the direct connection either: it is IPv6
   only, and GitHub's runners are not. To deploy, run **Deploy Supabase** from the Actions tab on `main`. To do the same by
   hand, with `psql` and the [Supabase CLI](https://supabase.com/docs/guides/cli) version that `deploy-supabase.yml` names:

   ```bash
   SUPABASE_DB_URL='postgresql://postgres.<project-ref>:<password>@<pooler-host>:5432/postgres' \
     scripts/migrate-push.sh SUPABASE_DB_URL
   supabase login
   supabase link --project-ref <project-ref>
   supabase functions deploy --use-api
   ```

   The deploy does not change sign-in settings. `supabase/config.toml` sets those for local development only, so steps 3 to 5
   are done in the dashboard.

3. **Authentication > Sign In / Providers:** turn on **Allow anonymous sign-ins**. Buying Pro creates an anonymous user.
4. Same page, **Apple:** turn it on and enter `com.pearsonmedia.Seddly` as the client ID. The app uses native sign-in, so
   the secret key can stay empty.
5. Same page, **Google:** turn it on and enter the web client ID and secret from section 4.
6. Set the function secrets listed in the checklist. A file is the easiest way. Delete it afterwards.

   ```bash
   supabase secrets set --env-file secrets.env --project-ref <project-ref>
   ```

   For private keys, `base64 < AuthKey_XXXXXXXXXX.p8 | tr -d '\n'` gives one line that the functions accept.
7. After the functions are deployed, schedule the silent push in the SQL editor. No migration does this, because it needs your
   project's address and secret. The secret is read from Vault, so it does not appear in the job:

   ```sql
   SELECT vault.create_secret('<CRON_SECRET>', 'cron_secret');

   SELECT cron.schedule('seddly-silent-push', '7 8,20 * * *', $$
     SELECT net.http_post(
       url := 'https://<project-ref>.supabase.co/functions/v1/send-silent-push',
       headers := jsonb_build_object(
         'Content-Type', 'application/json',
         'X-Cron-Secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'cron_secret')),
       body := '{}'::jsonb)
   $$);
   ```

8. Check the jobs: `SELECT jobname, schedule, active FROM cron.job;` must list `seddly-retention` and `seddly-silent-push`.
   If `seddly-retention` is missing, `pg_cron` was off during the migration. Turn it on and run:

   ```sql
   SELECT public.schedule_retention();
   ```

   The deploy job fails if this job is missing. If a migration warned about `auth.audit_log_entries`, give the
   migration role `SELECT`, `DELETE` and `BYPASSRLS` on it, or old sign-in logs are kept past 90 days.

To check a function from outside, call it without a token. Anything but 401 means that something is wrong:

```bash
curl -i -X POST https://<project-ref>.supabase.co/functions/v1/extract-commitments -d '{"text":"hello"}'
```

### If you host Supabase yourself

`deploy-supabase.yml` works only with a project on supabase.com. On your own server:

- Set `FUNCTIONS_VERIFY_JWT=false`. Each function checks its own callers, and Apple, Google and the scheduler have no
  Supabase token.
- Set `ENABLE_ANONYMOUS_USERS=true`, and set up the Apple and Google providers in the environment.
- Create the `anon`, `authenticated` and `service_role` roles and the `auth` schema first; the Supabase stack does this
  when it starts. Then apply migrations with `scripts/migrate-push.sh <database-url>`.
- Copy `supabase/functions/` into the functions volume and restart the functions container. Put the function secrets in that
  container's environment.
- Change the processor list in the privacy policy, because Supabase no longer holds the data.

## 3. Apple

Everything here is at <https://developer.apple.com/account> unless stated.

### Identifiers

1. **Identifiers > App Groups:** register `group.com.pearsonmedia.Seddly`.
2. **Identifiers > App IDs:** register five explicit IDs.

   | Bundle ID | Capabilities |
   |---|---|
   | `com.pearsonmedia.Seddly` | App Groups, Associated Domains, Push Notifications, Sign in with Apple |
   | `com.pearsonmedia.Seddly.ShareExtension` | App Groups |
   | `com.pearsonmedia.Seddly.Widget` | App Groups |
   | `com.pearsonmedia.Seddly.watchkitapp` | App Groups |
   | `com.pearsonmedia.Seddly.watchkitapp.complication` | App Groups |

3. Edit each ID that has App Groups and select the group.

### Keys

**Keys > +**. Each `.p8` file downloads once.

| Key | Goes to |
|---|---|
| Apple Push Notifications service | Supabase: `APNS_KEY_ID`, `APNS_PRIVATE_KEY` |
| Sign in with Apple, primary App ID `com.pearsonmedia.Seddly` | Supabase: `APPLE_SIGN_IN_KEY_ID`, `APPLE_SIGN_IN_PRIVATE_KEY` |
| App Store Connect > Users and Access > Integrations > Team Keys, role Admin (or App Manager with access to cloud-managed distribution certificates) | GitHub: `IOS_ASC_KEY_ID`, `IOS_ASC_ISSUER_ID`, `IOS_ASC_KEY_BASE64` |

### Certificate

Releases sign automatically. With the App Store Connect API key, Xcode creates or fetches an App Store profile for each of
the five App IDs, so there are no profiles to make or upload. If you change an App ID's capabilities, the next release
fetches a new profile by itself.

1. In Xcode, Settings > Accounts > Manage Certificates, add an **Apple Development** certificate. The archive is signed with
   it; the export then re-signs for the App Store.
2. In Keychain Access, export it with its private key as `.p12` and set a password. These are `IOS_DEV_CERT_BASE64`
   (`base64 -i Seddly.p12 | tr -d '\n'`) and `IOS_DEV_CERT_PASSWORD`.
3. The export signs with a cloud-managed Apple Distribution certificate, so the API key needs the **Admin** role, or
   **App Manager** with "Access to Cloud Managed Distribution Certificate". If you would rather keep your own Apple
   Distribution certificate, export it into the same `.p12` with the development one; Xcode then uses that one.

### App Store Connect

1. **Apps > +:** platform iOS, bundle ID `com.pearsonmedia.Seddly`.
2. **Subscriptions:** create one group. Put the Pro+ products at level 1 and the Pro products at level 2, so that moving to
   Pro+ counts as an upgrade.

   | Product ID | Length | US price | Introductory offer |
   |---|---|---|---|
   | `com.pearsonmedia.Seddly.pro.monthly` | 1 month | $4.99 | 1 week free |
   | `com.pearsonmedia.Seddly.pro.yearly` | 1 year | $39.99 | 1 week free |
   | `com.pearsonmedia.Seddly.proplus.monthly` | 1 month | $9.99 | 1 week free |
   | `com.pearsonmedia.Seddly.proplus.yearly` | 1 year | $79.99 | 1 week free |

3. **App Information > App Store Server Notifications:** set both the production and the sandbox address to
   `https://<project-ref>.supabase.co/functions/v1/subscription-webhook`, version 2. Send a test notification.
4. Copy the app's Apple ID, the group ID and your Team ID into `Seddly/Resources/Seddly.storekit`.

## 4. Google

### Play Console

1. Create the app with the package name `com.pearsonmedia.seddly`.
2. Create the upload key and back it up:

   ```bash
   keytool -genkeypair -v -keystore upload.keystore -alias upload -keyalg RSA -keysize 4096 -validity 10000
   base64 -i upload.keystore | pbcopy     # ANDROID_KEYSTORE_BASE64
   ```

3. Build the first bundle and upload it to **Internal testing** by hand:

   ```bash
   cd android
   KEYSTORE_FILE=/path/to/upload.keystore KEYSTORE_PASSWORD=... KEY_ALIAS=upload KEY_PASSWORD=... ./gradlew bundleRelease
   ```

   The bundle needs the backend settings from section 1 too. CI uses its run number as the version code, so this first bundle
   has code 1. If CI has already run, its number is higher and nothing clashes.
4. **Subscriptions:** create four products. Play IDs are lower case. Give each one auto-renewing base plan, and add the free
   trial offers if you want them.

   | Product ID | Period | US price |
   |---|---|---|
   | `com.pearsonmedia.seddly.pro.monthly` | Monthly | $4.99 |
   | `com.pearsonmedia.seddly.pro.yearly` | Yearly | $39.99 |
   | `com.pearsonmedia.seddly.proplus.monthly` | Monthly | $9.99 |
   | `com.pearsonmedia.seddly.proplus.yearly` | Yearly | $79.99 |

5. **Test and release > App integrity:** copy the SHA-256 of the app signing key to the GitHub variable `ANDROID_CERT_SHA256`.

### Google Cloud

Use one Google Cloud project.

1. **Google sign-in.** Set up the consent screen. Create an **OAuth client ID** of type Web application: its ID is
   `GOOGLE_WEB_CLIENT_ID`, and its ID and secret go to Supabase. Create two more of type Android with the package name, one
   with the SHA-1 of the app signing key and one with the SHA-1 of the upload key. No code uses those two IDs, but sign-in
   fails without them.
2. **Service account.** Turn on the Google Play Android Developer API. Create a service account and a JSON key. In Play
   Console > Users and permissions, invite its email address and allow it to view financial data, manage orders and
   subscriptions, and release to testing tracks. The JSON goes to `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` in Supabase and
   `ANDROID_PLAY_SERVICE_ACCOUNT_JSON` in GitHub. Two service accounts, one for each job, are safer. New permissions can take
   a day to work.
3. **Subscription events.** Create a Pub/Sub topic and let `google-play-developer-notifications@system.gserviceaccount.com`
   publish to it. Create a **push** subscription to `https://<project-ref>.supabase.co/functions/v1/play-rtdn-webhook`, turn on
   authentication, choose a service account and set an audience. Those two values are `GOOGLE_RTDN_SERVICE_ACCOUNT_EMAIL` and
   `GOOGLE_RTDN_AUDIENCE`. In Play Console > Monetization setup, enter the topic name and send a test notification.

## 5. Releases

### iOS

```bash
git tag v1.0.1
git push origin v1.0.1
```

`release.yml` runs the tests, archives with the newest release Xcode at or above `XCODE_MAJOR` (26), exports the IPA and
uploads it to TestFlight. It runs on the Mac named by `RUNNER_MACOS`, or on GitHub's `macos-26` if that variable is empty.

- **Version:** the tag without its `v`, so `v1.0.1` builds 1.0.1. A manual run takes the `version` input, then the tag it
  was started from, then `MARKETING_VERSION` in `project.yml`.
- **Build number:** the workflow's run number, or the `build_number` input. A re-run adds the attempt (`42.2`), so every
  upload has its own number.
- **Dry run:** Actions > iOS release > Run workflow, with **upload** off. It archives, signs, exports and checks the IPA,
  and uploads nothing.

Before building, the workflow stops with an error naming every missing secret. It also fails if `Release.xcconfig` holds a
placeholder or a URL without its host, if the built app's `Info.plist` lacks the real Supabase values, if a target is not
signed for distribution, or if the exported app's `aps-environment` is not `production`.

`aps-environment` comes from `APS_ENVIRONMENT` in `project.yml`, which is `development`. The export re-signs with the App
Store profile, which sets `production`. Do not write a fixed value in the entitlements file.

**Secrets** (Settings > Secrets and variables > Actions, at repository level or in the `production` environment):

| Secret | Value |
|---|---|
| `IOS_TEAM_ID` | The 10-character Team ID, Apple Developer > Membership |
| `IOS_ASC_KEY_ID` | The App Store Connect API key's ID (section 3, Keys) |
| `IOS_ASC_ISSUER_ID` | The issuer ID shown above the list of keys |
| `IOS_ASC_KEY_BASE64` | The `.p8` file in base64: `base64 -i AuthKey_XXXXXXXXXX.p8 \| tr -d '\n'` |
| `IOS_DEV_CERT_BASE64` | The `.p12` from section 3, Certificate, in base64 |
| `IOS_DEV_CERT_PASSWORD` | Its password |
| `SUPABASE_URL` | `https://<project-ref>.supabase.co`, no path. The AI endpoint is derived from it |
| `SUPABASE_ANON_KEY` | The project's anon key |

**Variables:**

| Variable | Value |
|---|---|
| `RUNNER_MACOS` | The self-hosted Mac's runner label. Empty: CI skips iOS and releases use GitHub's `macos-26` |

### Android

After `ANDROID_RELEASE_ENABLED` is `true`, every change to `android/` on `main` goes to internal testing. Promote it in Play
Console. The version name is `versionName` in `android/app/build.gradle.kts`.

### Going back

- **Website:** Cloudflare Pages > Deployments > Rollback.
- **Functions:** revert the commit. The deploy workflow restores the earlier code.
- **Database:** migrations only go forward. Write a new one that undoes the change. `scripts/apply-migrations.sh --status`
  shows what has been applied.
- **Apps:** a store cannot go back to an older build. Halt the rollout and release a fixed one with a higher number.

## 6. Website and domain

1. Add `seddly.com` to Cloudflare and change the name servers at the registrar.
2. Create the Pages project: `npx wrangler pages project create seddly --production-branch main`.
3. Create an API token with **Account > Cloudflare Pages > Edit** and nothing else. Save it and the account ID as GitHub
   secrets.
4. Run the **Website** workflow, then add `seddly.com` and `www.seddly.com` under the project's **Custom domains**. Add a
   redirect rule from `www` to the main domain.
5. Set up mail for the domain, for example with Cloudflare Email Routing. To send replies from the same address you need a mail
   provider, with SPF, DKIM and DMARC records.

`_headers` sends HSTS for all subdomains. Every subdomain must work over HTTPS.

## 7. Troubleshooting

| Symptom | Cause |
|---|---|
| iOS job waits and never starts | The Mac is off, the runner is stopped, or `RUNNER_MACOS` is not its label |
| "Xcode 26 or later is required" | Install a release Xcode 26 or later in `/Applications` and open it once. Betas are skipped |
| Release stops at "Missing secrets" | Add the secrets it names. See section 5 |
| Archive or export fails with "No profiles" or "No signing certificate" | The API key lacks the Admin role, or an App ID or its capabilities are missing. See section 3 |
| "No iPhone simulator" | Xcode > Settings > Components |
| `Invalid config file` from XcodeGen | Copy both `.sample` files in `Seddly/Config/` |
| Profile "doesn't include the … capability" | Turn that capability on for the App ID in section 3, then run the release again |
| Purchase works but the plan stays Free | Anonymous sign-in is off, or `APPLE_ALLOWED_ENVIRONMENTS` lacks `Sandbox`, or `PLAY_ALLOW_TEST_PURCHASES` is not `true`. The `verify-purchase` log says which |
| No products in the paywall | The paid apps agreement is not active, or an ID differs |
| Google sign-in fails only in the store build | The Android OAuth client for the app signing key is missing |
| Links open the website and not the app | `APPLE_TEAM_ID` or `ANDROID_CERT_SHA256` is not set. Phones can cache the old answer for a day |
