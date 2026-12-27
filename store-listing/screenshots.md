# Screenshots

The App Store set is made by a UI test from the debug build's demo data, so it always shows the app as it is:

```sh
xcrun simctl create "SD iPhone 6.9" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max
xcrun simctl create "SD iPad 13" com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB
scripts/export-screenshots.sh            # or: scripts/export-screenshots.sh iphone
```

The script runs `xcodegen generate`, builds signed ad hoc (so the App Group and Keychain work without a team), runs
`StoreScreenshotTests` (in `SeddlyUITests/StoreScreenshotTests.swift`) on each simulator in turn with the status bar at
9:41, exports the test's attachments from the `.xcresult` and checks every picture is 1320 x 2868 (iPhone) or
2064 x 2752 (iPad). `SKIP_BUILD=1` reuses the last build and `DERIVED_DATA` says where it is. The test skips itself
unless `TEST_RUNNER_SEDDLY_SCREENSHOTS=1` is set, which the script does, so CI's UI tests don't take them.

The demo data is in `UITestSupport.addDemoData`, which only debug builds have. The test starts the app with
`--uitesting --demo-data --demo-tier proPlus`, so nothing is held back by the Free plan, and adds `--demo-dark` for the
dark shot. The plans shot uses the Free plan with `--sample-data`, and `--demo-plans` shows the prices in `Seddly.storekit`, because a UI test can't point StoreKit at that file. All names
are made up.

| File in `screenshots/iphone-6.9/` and `screenshots/ipad-13/` | Screen |
|---|---|
| `01-ledger.png` | The ledger: one overdue, the rest due soon, with amounts and categories (on iPad, the heater open beside it) |
| `02-detail.png` | Brightline Movers' refund: the amount, the deadline, the shared message and why it counts as a promise |
| `03-profile.png` | Northside Rentals: 80% kept, the counts and the timeline |
| `04-review.png` | Three promises found in screenshots, waiting for Keep or Dismiss |
| `05-plans.png` | The plans on a Free account |
| `06-ledger-dark.png` | The ledger in dark mode |

Captions are added outside the app. At least 1 and at most 10 per size, PNG or JPEG, no transparency. The 6.9 inch
iPhone size stands in for the smaller iPhones, and the 13 inch iPad size is needed because the app runs on iPad.
