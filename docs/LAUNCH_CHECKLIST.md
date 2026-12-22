# Launch checklist

Everything that needs the owner: accounts, keys, decisions and store forms. Work from top to bottom, because later steps need
values from earlier ones. "How" points to the steps in [SETUP.md](../SETUP.md).

Put each secret straight where it belongs. Never send one by chat or email, and never commit it.

## 1. Decisions

- [ ] **Backend host.** The pipelines and the privacy policy assume Supabase's own hosted service. If you self-host, change
      the deploy workflow and the processor list in the privacy policy before launch.
- [ ] **Legal text.** Have a lawyer review the [terms](../website/src/pages/terms.astro) and
      [privacy policy](../website/src/pages/privacy/legal.astro). They leave out governing law, postal address, the company's
      state of registration, and any EU or UK representative, because those are yours to decide.
- [ ] **Processor agreements.** Accept the data processing terms of Supabase, Anthropic and Cloudflare. The policy relies on
      them.
- [ ] **Free trials.** `Seddly.storekit` gives all four paid plans a one-week trial. Create them in App Store
      Connect. Do not add trials in Play yet: the Android paywall sells the plain plans, as the pricing page says.

## 2. Domain and email

- [ ] Own `seddly.com` and add it to Cloudflare. (How: section 6)
- [ ] Create the mailboxes `support@`, `privacy@` and `legal@seddly.com`, send each one a message, and check that it arrives.
      The website, the policies and account deletion depend on them.

## 3. GitHub

- [ ] **Protect the self-hosted Mac.** Settings > Actions > General > "Approval for running fork pull request workflows" >
      **Require approval for all external contributors**. The repository is public, so without this a stranger's pull request
      could run code on your Mac. The check in `ci.yml` alone does not prevent it.
- [ ] Same page: workflow permissions **Read repository contents**.
- [ ] Settings > Advanced Security: turn on private vulnerability reporting, Dependabot alerts and secret scanning push
      protection.
- [ ] Settings > Environments: create `production` (iOS), `android-production` and `website`. Add yourself as a required
      reviewer on the first two. Limit `production` to tags `v*`, and the other two to `main`.
- [ ] Settings > Rules: require a pull request and passing checks before merging to `main`.

## 4. The Mac that runs iOS CI

- [ ] Install Xcode 16.3 or later in `/Applications` and open it once to accept the license. Xcode 26 is best, because the App
      Store requires it.
- [ ] Xcode > Settings > Components: install an iOS simulator and the watchOS platform.
- [ ] Install Homebrew, or run `brew install xcodegen xcbeautify` yourself.
- [ ] Check that the runner is online, and that the variable `RUNNER_MACOS` equals its label.
- [ ] Settings > Actions: cancel old runs still waiting for the Mac.
- [ ] Push a branch and get a green **Build and test (Xcode)**. **Nothing below matters until this passes: the iOS app has
      never been confirmed to compile.**

## 5. Supabase and Anthropic

- [ ] Understand this first: once the three `SUPABASE_` deploy secrets are in GitHub, **every backend change merged to `main`
      goes live with no prompt**, database migrations included.
- [ ] Create the Supabase project. Turn on the `pg_cron` and `pg_net` extensions before the first migration. (How: section 2)
- [ ] Add `SUPABASE_ACCESS_TOKEN`, `SUPABASE_PROJECT_REF` and `SUPABASE_DB_PASSWORD` to GitHub, and run **Deploy Supabase**.
- [ ] Turn on **anonymous sign-ins**. Without this no Pro purchase can be verified.
- [ ] Turn on the Apple and Google sign-in providers. Deploying never changes sign-in settings; they are set by hand.
- [ ] Set up a custom SMTP sender only if you later add email sign-in. Nothing uses it today.
- [ ] Check that `SELECT jobname FROM cron.job` lists `seddly-retention`. If not, the retention periods in the privacy policy
      are not being applied.
- [ ] Schedule the silent push job, which calls `send-silent-push` with the `X-Cron-Secret` header.
- [ ] Create an Anthropic API key with a monthly spending limit.
- [ ] Set every function secret below.
- [ ] Turn on daily backups, and restore one into a test project once.

| Function secret | Value |
|---|---|
| `ANTHROPIC_API_KEY` | Anthropic Console > API keys |
| `APPLE_TEAM_ID` | Apple Developer > Membership |
| `APPLE_SIGN_IN_KEY_ID`, `APPLE_SIGN_IN_PRIVATE_KEY` | A key with Sign in with Apple. Used to revoke Apple's grant when an account is deleted |
| `APPLE_SIGN_IN_CLIENT_ID` | Optional. Defaults to the app's bundle ID |
| `APPLE_ALLOWED_ENVIRONMENTS` | `Production,Sandbox`. The default is `Production` alone, which refuses purchases from TestFlight and App Review |
| `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_PRIVATE_KEY` | A key with Apple Push Notifications. The private key is the contents of the `.p8` file |
| `APNS_ENVIRONMENT` | Optional. Defaults to `production`, which is right for TestFlight and the App Store |
| `CRON_SECRET` | A long random value: `openssl rand -hex 32` |
| `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` | Google Cloud service account key |
| `GOOGLE_RTDN_AUDIENCE`, `GOOGLE_RTDN_SERVICE_ACCOUNT_EMAIL` | The Pub/Sub push subscription's audience and service account |
| `PLAY_ALLOW_TEST_PURCHASES` | `true` while testing. Remove it at launch, because test purchases are free |
| `EXTRACT_DAILY_LIMIT`, `DISPUTE_DAILY_LIMIT` | Optional. Default to 200 and 20 per user per day |

Supabase provides `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` to functions itself.

## 6. Apple

- [ ] Join the Apple Developer Program. (How: section 3)
- [ ] Register the App Group, five App IDs, three keys, the distribution certificate and five provisioning profiles.
- [ ] App Store Connect > Business: accept the Paid Apps agreement and add tax and bank details. Products do not load without
      this.
- [ ] Create the app and the four subscriptions, in one group with Pro+ above Pro.
- [ ] Set the App Store Server Notifications address to `subscription-webhook`, version 2, for production and sandbox.
- [ ] Replace the `REPLACE_WITH_` values in `Seddly/Resources/Seddly.storekit`.

## 7. Google

- [ ] Create a Play Console account. A new personal account must run a closed test before it can publish. (How: section 4)
- [ ] Set up the payments profile.
- [ ] Create the upload keystore and **back it up in two places**.
- [ ] Create the app and upload the first bundle by hand. Google does not accept the first one through its API.
- [ ] Create the four subscriptions.
- [ ] Create the Google sign-in clients, service account, Pub/Sub topic, and an authenticated push subscription to
      `play-rtdn-webhook`.

## 8. GitHub secrets and variables

Settings > Secrets and variables > Actions. Put the iOS secrets in the `production` environment, the Android ones in
`android-production`, and the rest at repository level.

| Secret | Used by |
|---|---|
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` (both environments) | iOS and Android release |
| `AI_EXTRACTION_ENDPOINT` | iOS release: `<SUPABASE_URL>/functions/v1/extract-commitments` |
| `APPLE_TEAM_ID` | iOS release |
| `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD` | iOS release. The first is base64 |
| `PROVISIONING_PROFILE_APP`, `PROVISIONING_PROFILE_SHARE_EXT`, `PROVISIONING_PROFILE_WIDGET`, `PROVISIONING_PROFILE_WATCH`, `PROVISIONING_PROFILE_WATCH_COMPLICATION` | iOS release. Each is base64 |
| `APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_API_KEY_ID` | iOS release |
| `APP_STORE_CONNECT_API_PRIVATE_KEY` | iOS release. The text of the `.p8` file, **not** base64 |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Android release. The first is base64 |
| `ANDROID_PLAY_SERVICE_ACCOUNT_JSON` | Android release. The JSON text |
| `SUPABASE_PROJECT_REF`, `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD` | Backend deploy, at repository level |
| `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID` | Website deploy |

| Variable | Set it when | Effect |
|---|---|---|
| `RUNNER_MACOS` | Now | Runs iOS CI on the self-hosted Mac |
| `GOOGLE_WEB_CLIENT_ID` | Google sign-in exists | Android release needs it |
| `ANDROID_RELEASE_ENABLED` = `true` | The first bundle was uploaded by hand | Uploads each `main` build to internal testing |
| `ANDROID_RELEASE_STATUS` = `draft` | Before Google's first review | Google accepts only drafts until then. Delete it afterwards |
| `APPLE_TEAM_ID` | Now | Website publishes the file that lets links open the iPhone app |
| `ANDROID_CERT_SHA256` | Play App Signing is on | The same for Android. Use the app signing key **and** the upload key, separated by a comma |
| `APP_STORE_ID` | The app is live in the App Store | Website shows the App Store link |
| `PLAY_STORE_LIVE` = `true` | The app is live on Google Play | Website shows the Play link |

## 9. First deployments

- [ ] Backend: **Deploy Supabase** is green, and calling a function without a token returns 401.
- [ ] Website: create the Pages project `seddly`, run **Website**, then connect the domain. Check `https://seddly.com/`,
      `/privacy/legal/`, `/delete-account/` and `/.well-known/apple-app-site-association`.
- [ ] iOS: push the tag `v1.0.0` and wait for the build in TestFlight.
- [ ] Android: upload the bundle to internal testing.

## 10. Test on real devices

Use a store test account and a phone that has never had Seddly on it.

- [ ] Free: share a screenshot, get a reminder, reach the five-item limit. Turn on airplane mode and do it again.
- [ ] Buy Pro, close and reopen the app, delete and reinstall it, and restore. Each time the plan is still there.
- [ ] Send text for AI reading. Turn off the network halfway: the item stays queued and can be tried again.
- [ ] Upgrade to Pro+, sign in on a second device, and check that an edit and a delete arrive on both.
- [ ] Refund or cancel a test purchase, and check that the plan ends.
- [ ] Open a `https://seddly.com/c/<id>` link from another app.
- [ ] Delete the account. In Supabase, check that the user is gone. On iPhone, check that Seddly is gone from Settings > your
      name > Sign in with Apple.
- [ ] Try VoiceOver, TalkBack, the largest text size and dark mode.
- [ ] Check the Watch app, widgets and complication.

## 11. Store listings

- [ ] Screenshots from the real apps, for each size the stores ask for.
- [ ] Privacy policy `https://seddly.com/privacy/legal/`, support `https://seddly.com/support/`, and terms.
- [ ] App Store privacy answers, from [PrivacyInfo.xcprivacy](../Seddly/Resources/PrivacyInfo.xcprivacy).
- [ ] Play Data safety form, from [DATA_SAFETY.md](../android/DATA_SAFETY.md), plus the photo permission declaration, content
      rating, target audience (13 and over) and account deletion address.
- [ ] Age rating and export compliance: the apps use only standard encryption.
- [ ] Review notes: how to add a promise without a real screenshot, why photo access is requested, and that text goes to an AI
      provider only after the user agrees. Attach a sample screenshot. Pro needs no sign-in, so no demo account is needed for
      it.

## 12. Launch day

- [ ] Release on the App Store in phases, and on Google Play to a small percentage first.
- [ ] Set `APP_STORE_ID` and `PLAY_STORE_LIVE`, and run **Website** again. The site stops saying that the apps are not out.
- [ ] Set `PLAY_ALLOW_TEST_PURCHASES` to nothing.
- [ ] Update the status line in `README.md` and "Supported versions" in `SECURITY.md`.

## Every month

- [ ] Look at function error logs, Anthropic spending, failed store notifications, and crashes in App Store Connect and Play
      Console. There is no crash reporting library, so the store consoles are the only source.
- [ ] Merge Dependabot updates. Renew the certificate and profiles once a year, before they expire.
