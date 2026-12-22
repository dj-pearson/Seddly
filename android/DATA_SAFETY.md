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
| Can users ask for their data to be deleted? | Yes. Settings > Data > "Delete account" removes the account and all synced data from the server, then everything on the phone. "Delete all data" clears the phone only. Also at <https://seddly.com/delete-account/> |
| Account deletion URL | `https://seddly.com/delete-account/` |
| Independent security review | No |

## Data types

Answer **No** to "shared" and choose no advertising or marketing purpose for every row.

| Data type | When | Required or optional | Processed ephemerally | Purpose |
|---|---|---|---|---|
| Personal info: Email address | Google sign-in for Pro+ sync | Optional | No | Account management |
| Personal info: Name | Part of the Google sign-in token, which Supabase Auth stores with the account. Seddly does not use it | Optional | No | Account management |
| Personal info: User IDs | Random ID created on purchase or restore | Optional | No | App functionality, Account management |
| Financial info: Purchase history | Product and purchase token, to verify a plan | Optional | No | App functionality |
| App activity: Other user-generated content | Screenshot text the user sends for AI reading; dispute summaries; the ledger when Pro+ sync is on | Optional | No | App functionality |
| App info and performance: Diagnostics | Google ML Kit, on every plan | Required | No | Analytics |
| App info and performance: Other app performance data | Google ML Kit, on every plan | Required | No | Analytics |
| Device or other IDs | ML Kit's per-installation identifier, on every plan | Required | No | Analytics |

The same sign-in token holds a link to the Google profile picture. The app never loads it, and the picture itself is not
collected.

Screenshot text is not marked ephemeral. Seddly's server does not store it, but Anthropic may keep API requests for up to
30 days.

The hosting provider's request logs can hold IP addresses. Google has no separate type for an IP address unless it is
used to work out a location, which Seddly does not do.

ML Kit sends this data itself. Seddly does not read it. Source:
<https://developers.google.com/ml-kit/android-data-disclosure>.

## Answer No for these

| Data type | Why |
|---|---|
| Photos | Read on the device by ML Kit. The image is never uploaded |
| Messages | Text from a screenshot is declared as user-generated content. The app has no access to SMS, email or chat apps |
| Calendar | "Add to calendar" opens the phone's calendar app with the entry filled in. Seddly has no calendar permission and reads nothing back |
| Files | An export is written only to the place the user picks or shares it to. No other files are read |
| Payment info | Handled by Google Play |
| Crash logs | No crash reporting library is included |
| Location, Contacts, Audio, Web browsing, Health | Not accessed |

## Other declarations in Play Console

- **Photo and video permissions:** `READ_MEDIA_IMAGES` is used by Pro to find new screenshots, which is a core feature that
  the system photo picker cannot do. Sharing or picking one image does not need it. Google reviews this declaration and can
  refuse it.
- **Other permissions:** `POST_NOTIFICATIONS` and `RECEIVE_BOOT_COMPLETED` for deadline reminders, `USE_BIOMETRIC` for the
  optional app lock, `INTERNET` for paid features, Google Play and ML Kit. None of these needs a declaration. Android does
  the fingerprint or face check and tells the app only whether it passed.
- **Ads:** none.
- **Financial features:** none. Seddly records amounts that people mention. It does not move money, lend or give advice.

## On the phone

- Sign-in tokens are encrypted with a key held in the Android Keystore. The ledger is in the app's private storage. Backups
  and transfers to another phone are turned off in the manifest and `data_extraction_rules.xml`.
- Settings > "What was sent" lists each time commitments or screenshot text left the phone. It cannot list what ML Kit
  sends, and says so.

## Before each release

1. Compare this file with the dependencies in `app/build.gradle.kts` and the permissions in `AndroidManifest.xml`.
2. Open the privacy policy and account deletion links in a private browser window.
3. If a library was added, look up its data disclosure and update this file, the privacy manifest and the policy.
