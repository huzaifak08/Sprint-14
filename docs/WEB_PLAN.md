# Digital Munshi on the web: plan

Read this first in any session that works on the web version. Keep it up to
date with progress and new decisions.

**Status:** step 1 planned, waiting for approval. No web code yet.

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
1. [ ] Web setup, hosting workflow and a simple sign-in page.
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

## Proposed for step 1 (not approved yet)
- Separate entry point `lib/web/main_web.dart`, so `lib/main.dart` and the
  Android build stay untouched.
- Separate `firebase.web.json` for Hosting, so a plain `firebase deploy` from
  the owner's PC never publishes the website.
- Workflow `web.yml`: analyze, test, build, deploy to one fixed preview
  channel. Live deploy only on a commit marked for publishing.
- The sign-in page only signs in and shows the account. It reads and writes no
  Firestore data.
