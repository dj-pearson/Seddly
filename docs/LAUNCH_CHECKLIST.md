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
- [ ] **OWNER: governing law and postal address.** Fill in `OWNER.governingLaw` and `OWNER.postalAddress` in
      [website/src/config.ts](../website/src/config.ts), worded by your lawyer. The terms show them once set. Until then every
      build warns, and a launch build (`APP_STORE_ID` or `PLAY_STORE_LIVE` set, or `OWNER_FACTS_REQUIRED=true`) **fails**.
- [ ] **OWNER: age rating against the terms.** The terms say users must be 13 or older, and Google Play's target audience is
      13 and over, but the suggested App Store answers in [store-listing/app-store.md](../store-listing/app-store.md) give
      4+. Decide one: raise the App Store rating to 13+ if App Store Connect lets you choose a higher rating than the
      questionnaire gives, or change section 4 of the terms to match the rating. Have the lawyer confirm.
- [ ] **License agreement.** The terms (section 13) say Apple's Standard EULA applies to the iPhone app. In App Store
      Connect, leave App Information > License Agreement as the standard one. If you ever add a custom EULA, change the
      terms too.
- [ ] **Processor agreements.** Accept the data processing terms of Supabase, Anthropic and Cloudflare. The policy relies on
      them.
- [ ] **Free trials.** `Seddly.storekit` gives all four paid plans a one-week trial. Create them in App Store
      Connect. Do not add trials in Play yet: the Android paywall sells the plain plans, as the pricing page says.

## 2. Domain and email

- [ ] Own `seddly.com` and add it to Cloudflare. (How: section 6)
- [ ] **OWNER: make seddly.com load.** Today the zone has Cloudflare name servers but no A/AAAA records, so nothing
      answers. Pages adds the record itself when you attach the domain:
  1. Cloudflare dashboard > Workers & Pages > Create > Pages > **Upload assets** (Direct Upload, not Git). Name the project
     exactly `seddly` and set its production branch to `main`. The workflow deploys with `--project-name=seddly
     --branch=main`, which publishes to production whichever Git branch ran it.
  2. My Profile > API Tokens > Create Token > Custom: permission **Account > Cloudflare Pages > Edit**, limited to your
     account. Copy the token.
  3. Copy the **Account ID** from the right side of the account's overview page.
  4. GitHub > Settings > Environments > `website` > Environment secrets: add `CLOUDFLARE_API_TOKEN` (step 2) and
     `CLOUDFLARE_ACCOUNT_ID` (step 3). Repository-level secrets work too.
  5. GitHub > Actions > **Website** > Run workflow on `develop`. Wait for both jobs to be green.
  6. Pages project `seddly` > Custom domains > Set up a domain: add `seddly.com`, then `www.seddly.com`. Because the zone is
     on the same Cloudflare account, Pages creates the CNAME records. Wait until both say Active.
  7. Check `dig +short seddly.com` returns addresses, and `https://seddly.com/` loads.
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
      reviewer on the first two. Limit `production` to tags `v*` (start dry runs from a tag too) and `android-production` to `main`. Limit `website` to the branches `develop` **and**
      `main`: the site deploys from both (work lands on develop; main gets releases), and a deploy from any other branch is
      refused by the environment rule.
- [ ] Settings > Rules: require a pull request and passing checks before merging to `main`.

## 4. The Mac that runs iOS CI

- [ ] Install a release Xcode 26 or later in `/Applications` and open it once to accept the license. The App Store requires
      26, and CI skips betas.
- [ ] Xcode > Settings > Components: install an iOS simulator and the watchOS platform.
- [ ] Install Homebrew, or run `brew install xcodegen xcbeautify` yourself.
- [ ] Check that the runner is online, and that the variable `RUNNER_MACOS` equals its label.
- [ ] Settings > Actions: cancel old runs still waiting for the Mac.
- [ ] Push a branch and get a green **Build and test (Xcode)**. **Nothing below matters until this passes: the iOS app has
      never been confirmed to compile.**

## 5. Supabase and Anthropic

- [ ] Understand this first: once the deploy secrets are in GitHub, **every backend change merged to `main`
      goes live with no prompt**, database migrations included.
- [ ] Start the self-hosted Supabase stack. Turn on the `pg_cron` and `pg_net` extensions before the first migration. (How: section 2)
- [ ] Install the deploy script and the restricted SSH key on the server, add the `DEPLOY_SSH_` secrets and `SUPABASE_DB_URL`
      to GitHub, and run **Deploy Supabase**. (How: section 2)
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
| `ANTHROPIC_MODEL` | Optional model id. Defaults to `claude-sonnet-5-6`, which has not been confirmed to exist. Check an id first with `ANTHROPIC_API_KEY=... supabase/scripts/check-anthropic-model.sh <id>`, which calls `GET https://api.anthropic.com/v1/models/<id>` and lists `GET /v1/models` if it is missing. An unknown id makes every AI call fail with `ai_unavailable` and an `ai_configuration_error` log line |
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
- [ ] Register the App Group, five App IDs and three keys, and export an Apple Development `.p12`. Releases sign automatically, so there are no profiles to make.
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

Settings > Secrets and variables > Actions. The iOS secrets can stay at repository level, where they are now, or move to the
`production` environment. Put the Android ones in `android-production`, and the rest at repository level.

| Secret | Used by |
|---|---|
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` (both environments) | iOS and Android release |
| `IOS_TEAM_ID` | iOS release. The 10-character Team ID |
| `IOS_ASC_KEY_ID`, `IOS_ASC_ISSUER_ID` | iOS release. App Store Connect API key, role Admin |
| `IOS_ASC_KEY_BASE64` | iOS release. The `.p8` file in base64 |
| `IOS_DEV_CERT_BASE64`, `IOS_DEV_CERT_PASSWORD` | iOS release. The Apple Development `.p12` in base64, and its password |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Android release. The first is base64 |
| `ANDROID_PLAY_SERVICE_ACCOUNT_JSON` | Android release. The JSON text |
| `DEPLOY_SSH_HOST`, `DEPLOY_SSH_USER`, `DEPLOY_SSH_KEY`, `DEPLOY_SSH_KNOWN_HOSTS` | Backend deploy, at repository level. `DEPLOY_SSH_PORT` too, if it is not 22 |
| `SUPABASE_DB_URL` | Backend deploy, at repository level. Connection string with the password, as the server itself reaches the database |
| `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID` | Website deploy |

| Variable | Set it when | Effect |
|---|---|---|
| `RUNNER_MACOS` | Now | Runs iOS CI and releases on the self-hosted Mac. Releases use GitHub's `macos-26` without it |
| `GOOGLE_WEB_CLIENT_ID` | Google sign-in exists | Android release needs it |
| `ANDROID_RELEASE_ENABLED` = `true` | The first bundle was uploaded by hand | Uploads each `main` build to internal testing |
| `ANDROID_RELEASE_STATUS` = `draft` | Before Google's first review | Google accepts only drafts until then. Delete it afterwards |
| `APPLE_TEAM_ID` | Now | Website publishes the file that lets links open the iPhone app. Without it every **Website** run warns, and the file is left out |
| `ANDROID_CERT_SHA256` | Play App Signing is on | The same for Android. Use the app signing key **and** the upload key, separated by a comma |
| `APP_STORE_ID` | The app is live in the App Store | Website shows the App Store link |
| `PLAY_STORE_LIVE` = `true` | The app is live on Google Play | Website shows the Play link |

## 9. First deployments

- [ ] Backend: **Deploy Supabase** is green, and calling a function without a token returns 401.
- [ ] Website: create the Pages project `seddly`, run **Website** on `develop`, then connect the domain (section 2). Check `https://seddly.com/`,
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
- [ ] App Store text, keywords, category, age rating, privacy answers and review notes: paste them from
      [store-listing/app-store.md](../store-listing/app-store.md). `node store-listing/check.mjs` checks the limits.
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
- [ ] Merge Dependabot updates. Renew the development certificate in `IOS_DEV_CERT_BASE64` once a year, before it expires.
