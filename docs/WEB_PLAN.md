# Digital Munshi on the web: plan

Read this first in any session that works on the web version. Keep it up to
date with progress and new decisions.

**Status:** step 1 done (owner checked the preview). Step 2 planned, waiting for
approval.

## Decisions (from the owner)

### Scope
- Flutter web, same codebase, based on `staging-ai` (`master` is far behind).
- Version 1: business, personal ledger, events and projects.
- Not in version 1: chat, calls, Drive backup, biometric lock, code scan.
- Same accounts, roles and permissions as the phone app. Email/password and
  Google sign-in.
- Online only: no business data kept in the browser. `sqflite` doesn't work on
  web, so a web storage layer goes behind the current cache interface.
- `dart:io` files: give the ones web needs a web version, keep the rest out of
  the web build.
- The Android app must keep working exactly as it does now.

### UI
- Professional desktop dashboard in the app's existing theme: same colours,
  fonts and Glass style, with light blur (blur is slow in browsers). Layouts
  and widgets can change for web.
- Left sidebar. Top bar with business switcher, date range and search.
- Dashboard: cards for sales, profit, expenses and stock, charts below.
- Lists: tables with sorting, filters, bulk actions and export.
- Editing: side panels instead of full-screen forms.
- Must also work well in a phone browser (that's where it is reviewed).
- Small first load, branded loading screen.

### Firebase
- Live project `sprint14-d3ab2`. There is no test project, so all data is real:
  never write, delete or bulk-change data. The owner tests in a business called
  "Web test".
- Web app: appId `1:911681711269:web:36bac815263e2761d9f14c`,
  messagingSenderId `911681711269`, authDomain
  `sprint14-d3ab2.firebaseapp.com`, storageBucket
  `sprint14-d3ab2.firebasestorage.app`.
- The deploy key is the GitHub secret `FIREBASE_SA_LIVE` (Hosting only). Never
  ask for it or print it.
- No changes to Firestore rules, Storage rules or Cloud Functions without
  asking. They affect the phone app and are deployed from the owner's PC.

### Address
- Live: https://digitalmunshi.huzaifakhan.com (custom domain on Firebase
  Hosting). https://sprint14-d3ab2.web.app is the same site.
- Use the custom domain in page metadata and in links the web app creates.

### Publishing
- Separate GitHub Actions workflow for web. `deploy.yml` (Android release)
  stays as it is.
- Each push to the web branch runs the tests and publishes a Hosting preview.
- Go live only when the owner says "publish".
- Never push to `master`: it triggers an Android release build.
- Google sign-in may not work on preview links; email/password must.

### Working together
- Short messages (read on a phone). After each step: what changed, what to
  check, the preview link. Say clearly if a test failed or was skipped.
- Show a preview after each step.

## Steps
1. [x] Web setup, hosting workflow and a simple sign-in page.
2. [ ] Web storage layer and dashboard layout.
3. [ ] Business screens.
4. [ ] Ledger, events and projects.

## Findings (27 Dec 2026)
- With Flutter **3.47.9** the unmodified app compiles for web, `flutter
  analyze` is clean and all tests pass. It hasn't been run in a browser.
- With Flutter **3.50.4** (current stable) `pubspec.lock` can't be used: pub
  upgrades Riverpod to 3.4.3, which doesn't compile with the committed
  `.g.dart` files. The web workflow must pin 3.47.9 and use
  `--enforce-lockfile`. `deploy.yml` uses unpinned stable, so the next Android
  release probably hits this too.
- The whole phone app compiled for web is 7.9 MB of JavaScript (2.1 MB
  gzipped), so the web build should leave out phone-only code.
- All 15 cache tables call `LocalCacheManager.getDatabase()` and use sqflite's
  `Database` directly. That is the seam for the web storage layer (step 2).
- `GoogleSignIn.authenticate()` isn't available on web; web needs Firebase's
  own Google popup.
- Loading the user profile (`CurrentUserNotifier`) can write a push token to
  the profile. Web must skip that.

## Step 1: how it works
- Preview: https://sprint14-d3ab2--preview-2dl6fn40.web.app (same link after
  every push; lapses 30 days after the last one).
- First load is about 2.4 MB, measured on the preview.
- The cloud environment "Sprint-14 web" allows the site's addresses and
  installs Flutter 3.47.9.
- Entry point `lib/web/main_web.dart`; web code lives in `lib/web/`, tests in
  `test/web/`. `lib/main.dart` and the Android build are untouched.
- `firebase.web.json` holds the Hosting config, apart from `firebase.json`, so
  a plain `firebase deploy` from the owner's PC never publishes the website.
- `.github/workflows/web.yml`: every push to `staging-ai-db58x7` is analyzed,
  tested, built and deployed to one fixed preview channel (`preview`). It goes
  live only when the pushed commit's message starts with `publish web:`. Use
  that only after the owner says "publish".
- The public web API key isn't in the repo: the workflow asks Firebase
  for it with the deploy key (`apps:sdkconfig`) and passes it to the build.
- `web/index.html` lists Firebase parts that aren't downloaded
  (`flutterfire_ignore_scripts`). Step 2 must take `firestore`, `storage` and
  `functions` off that list.
- Signing in reads and writes no Firestore data.

## Decisions for step 1 (defaults the owner accepted)
- Sign-in only, no sign-up on web. A Google account that is new to the app is
  signed out again and told to start in the phone app (Firebase has created an
  empty login for it by then; no profile).
- Opens in the Glass theme; light and dark can come later.
- Stays signed in after the browser closes.

## Proposed for step 2 (not approved yet)
### Storage
- An in-memory `Database` written in Dart, set as `LocalCacheManager.database`
  by the web entry point. Table classes and providers keep working as they are;
  closing or reloading the page empties it. Any query it doesn't know throws,
  rather than returning wrong data.
- Tests run the same operations on it and on real SQLite (`sqflite_common_ffi`,
  already a dev dependency) and compare the results.
- Rejected: `sqflite_common_ffi_web`. It bumps several locked packages, and its
  `sqlite3` dependency has a build hook that could add a native library to the
  Android app.
### Small changes to shared code (behind `kIsWeb`, so no change on phones)
- `getDeviceToken()` returns null on web: no push token is written.
- Signing out skips calls, chat, reminders and presence.
### Layout
- Sidebar on desktop, drawer on phones. Top bar: business switcher, date range,
  refresh, account menu. Search comes in step 3, with the lists it searches.
- Cards: sales, profit, expenses, stock. Charts: revenue trend, and sales
  against expenses. Reuses the phone's calculations, business time zone and
  permissions, so the numbers match.
- Read-only: no adding, editing or deleting until step 3.
### Needed before editing arrives in step 3
- Providers save in memory first and upload in the background, and a failed
  upload is only logged. On web a reload would lose it, so step 3 needs a
  visible saved / not saved state and a warning before closing the page.
