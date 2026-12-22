# Google Play: Data safety answers

Copy these answers into Play Console > App content > Data safety. They must agree with the code, with
`Seddly/Resources/PrivacyInfo.xcprivacy` and with <https://seddly.com/privacy/legal/>. If one changes, check them all.

Google counts data as **collected** when it leaves the device, including through a library. Passing data to a company that
processes it for us (Supabase, Anthropic) is not **sharing**.

## Overview

| Question | Answer |
|---|---|
| Does the app collect or share any of the required user data types? | Yes |
| Is all collected data encrypted in transit? | Yes. Cleartext traffic is disabled in `network_security_config.xml` |
| Can users create an account? | Yes: Google sign-in, for Pro+ sync. Pro also creates a random ID with no sign-in |
| Can users ask for their data to be deleted? | Yes, in Settings and at <https://seddly.com/delete-account/> |
| Account deletion URL | `https://seddly.com/delete-account/` |
| Independent security review | No |

## Data types

Answer **No** to "shared" and choose no advertising or marketing purpose for every row.

| Data type | When | Required or optional | Processed ephemerally | Purpose |
|---|---|---|---|---|
| Personal info: Email address | Google sign-in for Pro+ sync | Optional | No | Account management |
| Personal info: User IDs | Random ID created on purchase or restore | Optional | No | App functionality, Account management |
| Financial info: Purchase history | Product and purchase token, to verify a plan | Optional | No | App functionality |
| App activity: Other user-generated content | Screenshot text the user sends for AI reading; dispute summaries; the ledger when Pro+ sync is on | Optional | No | App functionality |
| App info and performance: Diagnostics | Google ML Kit, on every plan | Required | No | Analytics |
| App info and performance: Other app performance data | Google ML Kit, on every plan | Required | No | Analytics |
| Device or other IDs | ML Kit's per-installation identifier, on every plan | Required | No | Analytics |

Screenshot text is not marked ephemeral. Seddly's server does not store it, but Anthropic may keep API requests for up to
30 days.

Security records on the server hold IP addresses for 90 days. Google has no separate type for an IP address unless it is
used to work out a location, which Seddly does not do.

ML Kit sends this data itself. Seddly does not read it. Source:
<https://developers.google.com/ml-kit/android-data-disclosure>.

## Answer No for these

| Data type | Why |
|---|---|
| Photos | Read on the device by ML Kit. The image is never uploaded |
| Messages | Text from a screenshot is declared as user-generated content. The app has no access to SMS, email or chat apps |
| Calendar | A deadline can be written to the device calendar. Nothing from the calendar leaves the device |
| Payment info | Handled by Google Play |
| Crash logs | No crash reporting library is included |
| Location, Contacts, Audio, Files, Web browsing, Health | Not accessed |

## Other declarations in Play Console

- **Photo and video permissions:** `READ_MEDIA_IMAGES` is used by Pro to find new screenshots, which is a core feature that
  the system photo picker cannot do. Sharing or picking one image does not need it. Google reviews this declaration and can
  refuse it.
- **Ads:** none.
- **Financial features:** none. Seddly records amounts that people mention. It does not move money, lend or give advice.

## Before each release

1. Compare this file with the dependencies in `app/build.gradle.kts` and the permissions in `AndroidManifest.xml`.
2. Open the privacy policy and account deletion links in a private browser window.
3. If a library was added, look up its data disclosure and update this file, the privacy manifest and the policy.
