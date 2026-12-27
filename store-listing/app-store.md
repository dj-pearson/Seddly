# App Store listing (iOS, en-US)

The text to paste into App Store Connect. Each field is the fenced block under its heading. `node store-listing/check.mjs`
checks the limits; CI runs it with the website build. Keep the description in line with what the app really does: screenshots
are read on the device, and AI reading is optional, paid and asks first. The screenshots and how to make them again are in
[screenshots.md](screenshots.md).

## Name (30)

```text
Seddly: Promise Tracker
```

## Subtitle (30)

```text
Reminders from screenshots
```

## Keywords (100)

Comma-separated, no spaces, no word that is already in the name or subtitle (Apple indexes those anyway).

```text
commitment,deadline,landlord,dispute,evidence,agreement,proof,accountability,contractor,refund,owed
```

## Promotional text (170)

```text
Screenshot a promise from a text, email or DM. Seddly finds who promised what and by when, reminds you when it is due, and keeps a dated record in case you need it.
```

## Description (4000)

```text
People make promises over text, email and DMs every day: the landlord who will fix the heating by Friday, the contractor who will refund the deposit, the friend who will pay you back. Seddly keeps track of them.

Share a screenshot to Seddly, or type the promise in. Seddly reads the text on your iPhone, suggests who promised what and by when, and reminds you when it is due. You check and correct every suggestion before it is saved.

PRIVATE BY DEFAULT
• The free plan works entirely on your iPhone. No account, no sign-in.
• Screenshots are read on the device and never uploaded.
• No ads, no analytics, no tracking.

WHAT YOU GET FOR FREE
• Up to 5 active promises and 30 days of history
• Add by the share sheet or by hand
• Deadline reminders
• A record of each person or company: what they promised, what they kept, what is overdue

PRO
• No limit on active promises, and one year of finished ones
• Seddly checks for new screenshots when you open it
• Optional AI reading for the harder screenshots. Before anything is sent, you see the extracted text and can edit it or keep it on the device. Only the text is sent, never the screenshot. It goes to Seddly's server and to Anthropic, whose Claude model reads it.

PRO+
• Everything in Pro, plus your full history
• Sync between your devices with Sign in with Apple
• Dispute summaries written by AI from your records of one person or company, saved as a PDF. You choose each time whether to send the records to the AI or to make a plain timeline on the device. Check the summary before you use it.
• Escalation letter templates and API access

Seddly is a personal record, not legal advice. Text recognition and AI can misread a name, date or amount, so check anything that matters and keep your original messages.

SUBSCRIPTIONS
Pro and Pro+ are monthly or yearly subscriptions. Payment is charged to your Apple Account when you confirm. A subscription renews automatically unless you cancel at least 24 hours before the end of the period. Manage or cancel it in Settings, your name, Subscriptions. Prices and any free trial are shown in the app before you buy.

Terms of use (Apple's Standard EULA applies): https://seddly.com/terms/
Privacy policy: https://seddly.com/privacy/legal/
```

## URLs

| Field | Value |
|---|---|
| Support URL | https://seddly.com/support/ |
| Marketing URL | https://seddly.com/ |
| Privacy Policy URL | https://seddly.com/privacy/legal/ |
| License Agreement | Leave as Apple's Standard License Agreement (the terms say it applies) |

## Category

- Primary: Productivity
- Secondary: Utilities

## Age rating (suggested answers)

Answer "None" or "No" to every content question: violence, sexual content or nudity, profanity, horror, alcohol, tobacco or
drugs, gambling and simulated gambling, contests, medical or treatment information.

| Question | Answer | Why |
|---|---|---|
| Unrestricted web access | No | Links open in Safari; there is no in-app browser |
| User-generated content shared with other users | No | Records are private. A shared `seddly.com/c/` link shows one item to whoever the user sends it to; there is no feed, chat or profile |
| Messaging and chat | No | |
| Advertising | No | |
| Age assurance / parental controls | No | |

This gives the lowest rating (4+). The terms of use require users to be 13 or older: that mismatch is an owner decision, see
docs/LAUNCH_CHECKLIST.md section 11.

## App Privacy (nutrition label)

Matches `Seddly/Resources/PrivacyInfo.xcprivacy`. Tracking: **No**. Every type below is **linked to the user**, **not used for
tracking**, and its only purpose is **App Functionality**.

| Data type (App Store Connect) | Collected when | Linked | Tracking | Purpose |
|---|---|---|---|---|
| Identifiers > User ID | Pro and Pro+: the account ID that confirms the subscription | Yes | No | App Functionality |
| Identifiers > Device ID | Pro and Pro+: the device push token for background checks | Yes | No | App Functionality |
| Purchases > Purchase History | Pro and Pro+: the purchase sent to verify the plan | Yes | No | App Functionality |
| Contact Info > Email Address | Pro+ only: from Sign in with Apple (can be a private relay address) | Yes | No | App Functionality |
| User Content > Other User Content | Pro text sent for AI reading, Pro+ synced records and dispute summaries | Yes | No | App Functionality |

Not collected: photos (screenshots never leave the device), location, contacts, browsing history, usage data, diagnostics.

## Review notes

```text
No demo account is needed.

- Free and Pro need no sign-in. Pro uses an anonymous ID created when you buy.
- Pro+ sync uses Sign in with Apple. Please use your own Apple ID; nothing else is required.

How to test with the attached sample screenshot:
1. Save the attached image to Photos.
2. In Photos, tap Share, then Seddly. Or open Seddly and tap Add commitment (+) to type it by hand.
3. Seddly reads the text on the device and suggests the promise, the person and the due date. Confirm it to save it and schedule a reminder.

Photo access is asked only to find new screenshots (Pro). The share sheet and manual entry work without it.

AI reading (Pro) is optional. Before any text is sent, Seddly shows the extracted text, which can be edited, and offers "Don't send, use on-device detection". Only the text is sent, never the screenshot.

Subscriptions can be bought with a sandbox account. To test Pro+, buy it, then open Settings, Account in the app and sign in with Apple to turn on sync. Dispute summaries are under a person or company, Documents, Dispute summary, and are written by AI only after you choose "Send and write with AI".

Account deletion: Settings, at the bottom, "Delete account and all data".
```
