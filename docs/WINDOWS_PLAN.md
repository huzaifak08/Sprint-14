# Windows app

The plan and ideas are in the shared sheet "Digital Munshi: app plan". This
file keeps what a developer needs to know.

## Decisions

- A real Flutter app that works offline. No chat or calls in version 1. Only
  for the owner and the team for now.
- `apps/windows` is a project of its own that uses the phone app's package
  (models, cache, providers, permissions, forms). What only Windows needs,
  such as its SQLite library, never gets into the phone app.
- The offline storage is the phone's SQLite cache, in
  `%APPDATA%\Digital Munshi`.
- Firebase uses the website's public settings; the build reads the key from
  the live website, so no secret is involved.
- `isPhoneApp` (`lib/helpers/app_platform.dart`) marks what only phones do:
  push tokens, reminders and the online dot.
- Shared packages stay on the phone app's versions
  (`apps/windows/test/versions_test.dart`), except Firebase, see below.

## Step 1: trial (30 Dec 2026)

Sign in with email, see the latest sales and expenses, add more with the
phone's forms, work offline, upload later (`UploadWatcher`).

Is Firebase reliable enough on Windows? Tested on GitHub's Windows machines
against local servers with the real `firestore.rules`:

- cloud_firestore 6.10.2 closed the app in 2 of about 18 runs, when a sale and
  an expense were uploaded at the same moment: its Windows code shared the
  list of transactions between threads without a lock.
- 7.3.0 has that lock. With it, the same test passed 48 of 48 times, and 480
  quick uploads arrived once each. Only `apps/windows` overrides the version;
  remove that when the phone app moves to Firebase 7 too.

Not in the trial: Google sign-in (needs a "Desktop app" OAuth client), the
dashboard and the other pages, updates.

Found and fixed in the shared code: something added, edited or deleted at the
very moment a sync ended could be missing, old or back in the list until the
next refresh. Expenses, ledger, projects and events now save before they show,
as sales do, and a sync shows what's in the cache at its end
(`test/providers/save_before_show_test.dart`).
Also fixed there: an edit made while a sync was storing its cloud copies, or
while its upload failed, could be overwritten by the older copy. Cloud copies
now go through `LocalCacheManager.saveFromCloud`, which never touches rows with
changes to upload.

## Testing

`.github/workflows/windows.yml` runs on every push that touches the app:
checks, installer, a silent install that opens the app, and the offline test.
A commit message with `[stress]` also runs the crash hunt.
