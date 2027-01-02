# Digital Munshi on the web: plan

Read this first in any session that works on the web version. Keep it up to
date with progress and new decisions.

**Status:** all four steps are built and on the preview; the owner still has to
test steps 2 to 4 with a real account. (On 27 Dec 2026 they asked for the whole
plan to be completed without stopping for approval between steps.) Published
on 28 Dec 2026, when the owner said so; later changes go live the same way.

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
  fonts and dark style (first Glass, dark since 31 Dec 2026). Layouts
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
2. [x] Web storage layer and dashboard layout.
3. [x] Business screens.
4. [x] Ledger, events and projects.

## Findings (27 Dec 2026)
- With Flutter **3.47.9** the unmodified app compiles for web, `flutter
  analyze` is clean and all tests pass. It hasn't been run in a browser.
- With Flutter **3.50.4** (current stable) `pubspec.lock` can't be used: pub
  upgrades Riverpod to 3.4.3, which doesn't compile with the committed
  `.g.dart` files. The web workflow must pin 3.47.9 and use
  `--enforce-lockfile`. `deploy.yml` (Android) is pinned to 3.47.9 too, since
  28 Dec 2026, at the owner's request; it takes effect once merged to `master`.
  Change both versions together.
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
- `.github/workflows/web.yml`: every push to `staging-ai` is analyzed,
  tested, built and deployed to one fixed preview channel (`preview`). It goes
  live only when the pushed commit's message starts with `publish web:`. Use
  that only after the owner says "publish".
- The public web API key isn't in the repo: the workflow asks Firebase
  for it with the deploy key (`apps:sdkconfig`) and passes it to the build.
- `web/index.html` lists Firebase parts that aren't downloaded
  (`flutterfire_ignore_scripts`): only `messaging`, since step 2.

## Decisions for step 1 (defaults the owner accepted)
- (Until 2 Jan 2027, see Sign-up below.)
- Sign-in only, no sign-up on web. A Google account that is new to the app is
  signed out again and told to start in the phone app (Firebase has created an
  empty login for it by then; no profile).
- Uses the phone's dark theme, not Glass, which is slow in a big window (owner,
  31 Dec 2026).
- Stays signed in after the browser closes.

## Step 2: how it works (approved, built)
### Storage
- `lib/web/storage/`: an in-memory `Database` in Dart, set as
  `LocalCacheManager.database` by `main_web.dart`. Table classes and providers
  work as they are; closing or reloading the page empties it. A query it
  doesn't know throws, rather than returning wrong data.
- `test/web/memory_database_test.dart` runs the same operations on it and on
  real SQLite and compares the results. New SQL in a table class needs a case
  there.
- Rejected: `sqflite_common_ffi_web`. It bumps several locked packages, and its
  `sqlite3` dependency has a build hook that could add a native library to the
  Android app.
- Signing out, or another account signing in from another tab, reloads the
  page, so nothing of the old account stays in memory. That replaces the
  planned `kIsWeb` branches in the phone's sign-out.
- The browser keeps only the sign-in session and the ID of the last business.
### Shared code that changed
- `getDeviceToken()` returns null on web. Opening the page writes nothing, except
  a missing profile (since sign-up, 2 Jan 2027).
- `lib/cache/sync/cloud_loads.dart`: business, sale, product, expense and user
  providers record whether their last download worked. The phone doesn't read it;
  web needs it to tell "nothing there" from "not loaded" and "failed".
- `LocalCacheManager.createTables` was taken out of `onCreate`; same tables.
### Dashboard (`lib/web/dashboard/`)
- Sidebar from 1000 px, drawer below.
- Top bar: business switcher, period (today, month, year, all time, own dates),
  search, refresh, account menu.
- Cards: sales, net profit, expenses, stock at cost with low / sold out counts.
  Charts: sales trend, sales and expenses; each can be shown as a table.
- Same maths as the phone, checked in `test/web/dashboard_figures_test.dart`.
  Permissions decide what is shown and downloaded.
- Refreshes on opening, on the button, and on coming back after 5 minutes.
- A failed load shows an error, never zeros. A failed refresh keeps the figures
  and says how old they are.
- Doesn't fill in a business's missing time zone, as the phone does; it uses the
  browser's until then.
### Checked with
- The built app in Chromium against local Auth and Firestore emulators with
  made-up data and the real `firestore.rules`: owner on desktop and phone sizes,
  salesman on desktop. No write requests, documents unchanged.

## Steps 3 and 4: how it works (built together, one push)
### Saving
- The phone's providers are reused: they save in memory first and upload in the
  background. `WebSaveState` (`lib/web/storage/web_save_state.dart`) watches the
  storage and shows Saving, Saved or "Not saved" in the top bar. "Not saved"
  comes after 12 seconds, retries every 20, and can be tapped to retry.
- While something isn't saved, the browser warns before the page is closed, and
  signing out waits up to 8 seconds, then asks.
- Stock after a sale is lowered in the cloud by the `reconcileSale` function,
  as for the phone.
### Pages
- `WebSection` lists the pages and which permission each needs. The sidebar
  shows only those; Projects only for the app's owner, as on the phone.
- `WebTable`: sorting, filters, selection with bulk delete (only rows the role
  may delete), CSV export of what is shown; a plain list under 720 px.
- Sales, Products, Expenses, Ledger and Projects are tables. Team and Events
  reuse the phone's screens; Events shows list and detail side by side.
- Forms are the phone's own, in a side panel (full width on a phone).
  Clicking outside or Escape doesn't close a form, so typing isn't lost.
- Creating and editing a business has a web form (`WebBusinessForm`), because
  the phone's uses `dart:io` for the logo. Settings and activity log are the
  phone's.
- Invites waiting for an answer appear as a banner with Accept and Decline.
- Search filters the open table; on the dashboard it finds sales, products and
  expenses.
- The pages are downloaded after the dashboard (deferred), so the first load
  stays small.
### Addresses (28 Dec 2026)
- Each page has its own address (`WebAddress`): `/sales?business=…&dates=month`,
  `/events?open=…`. Chrome's reload starts the app again, as it does for any
  site, and the address brings back the page, business, dates and open event or
  project. Search text, table filters and half-filled forms are not kept.
- Search text stays out of the address, because browsers keep a history of them.
- Changing pages replaces the address instead of adding to the history, so Back
  works as before (closes what is open, then goes to the dashboard).
- A new page in `WebSection` also needs adding to the `X-Frame-Options` rule in
  `firebase.web.json`.

### Profile (28 Dec 2026)
- `/profile`, in the sidebar and the account menu: photo, name, email, member
  since, activity counts, change or set a password, connect Google. As on the
  phone.
- Deleting the account stays on the phone: it also removes the chats kept there
  and their Drive backup. The page says so.
- Photos come from Storage itself (`users/{uid}/profile_pic.jpg`), then from the
  link saved on the profile. Phones follow the saved link.
- The bucket has no CORS settings, so a page may not read a photo's bytes and
  only letters showed. `AppNetworkImage` then shows it as an HTML image on web
  (business logos too). In browser tests, answer photo requests with
  `access-control-allow-origin: https://nobody.example`: Playwright otherwise
  adds the permission itself and hides this.
- Saving a profile from the web never writes the push tokens, because the
  browser's copy may be older than the phone's.

### Decisions made while building
- CSV for export (opens in Excel and Google Sheets). Passwords, keystore
  passwords and backup codes of projects are never exported.
- No savings reminders on web: the browser can't schedule them. The phone still
  does.
- No chat buttons on the web's Team page.
- Project PDF: Download as well as Share, on phone and web (28 Dec 2026). It
  uses `FilePicker.saveFile`: a phone asks where to save, a browser downloads.
- Closed testing releases of a project are on the website too (30 Dec 2026):
  plan, record, correct and undo, with the phone's own `ReleasesSection`. In
  the Windows app too, since that shows the website's pages.
  Release reminders are pushed to the phone only.

### Phone code that changed
- `EventLedgersView` has an optional `onOpen`; the Team page hides chat buttons
  on web; `SavingsReminderService` does nothing on web; ledger, event and
  project providers record `CloudLoads`. Nothing changes on the phone.
### Checked with
- The built app in Chromium against local emulators with the real rules and
  made-up data: create a business, add a product, record and edit a sale,
  add expenses and a ledger entry, create both kinds of event, delete selected
  sales, products, expenses and ledger entries, export CSV, offline and back.
  Every page on desktop and phone sizes.
- Not checked: real accounts and data, Google sign-in, logo upload, sending and
  accepting an invite, Cloud Functions, an Android build.
- `WebApp` and its pages are also the Windows app (30 Dec 2026,
  `docs/WINDOWS_PLAN.md`): a change here changes both. What only a browser does
  stays in `lib/web/browser/`.

## Fixes on 31 Dec 2026

- The refresh button kept turning (web and Windows): one time was kept for all
  downloads, so after refreshing one page, another page waited for a download
  nobody had started. Each download now has its own time, and a refresh gives up
  after 45 seconds.
- Back in the browser tab, typing did nothing until the field was clicked:
  Flutter lets go of the field when the tab is left. `KeepTyping` gives it back
  (computers only; on phones only a tap opens the keyboard).

## Download for Windows (1 Jan 2027)

- A button at the top right (sign-in page and top bar; only an icon below
  1280 px) opens the app's page in the Microsoft Store (`windows_download.dart`). The Store and not the
  installer: its version is signed, so Windows shows no warning. The button is
  not in the Windows app itself.

## Toasts (1 Jan 2027)

- On the website and in the Windows app a toast is as wide as its text (at most
  420 px), in the top right corner. Phones keep the full width.

## Sign-up (2 Jan 2027)

- New accounts can be made on the website and in the Windows app, with the phone
  app's own code and rules (`AuthService.registerWithEmail`), at the owner's
  request. Before, only the phone app could, which has no public download.
- `web_sign_up_page.dart`: name, email, password twice. Google makes an account on
  first use (on Windows only once its Google client exists).
- `web_account_page.dart`: waits for the verified email, looks every 5 seconds, and
  can send the email again once a minute.
- If saving the profile fails during sign-up, the next start makes it, as on the
  phone.
- Still only in the phone app: deleting an account.
- After verifying, Firestore is reconnected (web and Windows): its open
  connection keeps the old rights, and the first download was refused.
- Published on 2 Jan 2027, with Windows 1.0.63.
- Checked in Chromium with local servers: sign-up, both emails, verifying, the first
  dashboard. Not checked: a new Google account, and a real email.
