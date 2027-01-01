# Windows app

The plan and ideas are in the shared sheet "Digital Munshi: app plan". This
file keeps what a developer needs to know.

## Decisions

- A real Flutter app that works offline. Only for the owner and the team for
  now. Chat since 31 Dec 2026, at the owner's request; no calls.
- `apps/windows` is a project of its own that uses the phone app's package
  (models, cache, providers, permissions, forms). What only Windows needs,
  such as its SQLite library, never gets into the phone app.
- The offline storage is the phone's SQLite cache, in
  `%APPDATA%\Digital Munshi`.
- Firebase uses the website's public settings; the build reads the key from
  the live website, so no secret is involved.
- `isPhoneApp` (`lib/helpers/app_platform.dart`) marks what only phones do:
  push tokens, the camera and the chat backup
  on Google Drive. `hasChat` is false only on the website.
- Shared packages stay on the phone app's versions
  (`apps/windows/test/versions_test.dart`), except Firebase, see below.

- What only this app has (30 Dec 2026), chosen by the owner: keyboard shortcuts,
  receipts and reports as PDF (downloads only, no printing), products from
  Excel, savings reminders. The website stays without them; `DesktopExtras`
  says where they appear on the shared pages. Not chosen: right-click menu,
  barcode scanner.
- Stage 1 is the website, exactly (30 Dec 2026): the app shows the website's own
  `WebApp` and pages, not copies, so theme, design and padding can't drift
  apart. Differences for desktop come in stage 3, one by one.

## How it fits together

| Part | Where |
|---|---|
| Start: storage, Firebase, saved session, then `WebApp` | `apps/windows/lib/start/start_app.dart` |
| Sign-in, through the phone's `AuthController` | `apps/windows/lib/auth/windows_auth.dart` |
| Looking for a new version, and installing it after a yes | `apps/windows/lib/updates/` |
| Google sign-in in the user's browser | `apps/windows/lib/auth/google_sign_in_page.dart` |
| Which data was downloaded, kept across restarts | `apps/windows/lib/start/saved_loads.dart` |
| The website's font (Roboto, named "Segoe UI") | `apps/windows/fonts`, `pubspec.yaml` |
| The logo and pictures (`AppAssets.folder`) | `lib/helpers/app_assets.dart` |
| Files in the cloud: pictures, chat photos, videos, documents, voice | `apps/windows/lib/files/cloud_files.dart` |
| Chat: the phone's `ChatsView` and `ChatView` beside each other | `apps/windows/lib/chat/chats_page.dart` |
| Chat: notifications, online dot, shrinking photos | `apps/windows/lib/chat` |
| Chat: shrinking videos, opening files in other programs | `apps/windows/windows/runner/media_tools.cpp` |
| One window, its size and place (registry, `HKCU\Software\Digital Munshi`), smallest size | `apps/windows/windows/runner/one_window.cpp`, `window_place.cpp`, `flutter_window.cpp` |
| Where the shared pages have room for this app's extras, and the shortcuts | `lib/web/desktop_extras.dart` |
| Receipts and reports | `apps/windows/lib/pdf` |
| Products from Excel | `apps/windows/lib/products` |
| Savings reminders, through the phone's `SavingsReminderService` | `apps/windows/lib/reminders` |
| All pages, forms, charts, tables | `lib/web` |
| Uploading later, and the cloud icon | `lib/web/storage/web_save_state.dart` |

Different from the website, because a PC app has to be:

- Entries made offline stay on the PC ("On this PC") and upload later. The
  website loses them when the page closes.
- "Export" and "Save PDF" ask where to save.
- Signing out doesn't reload a page; `WindowsAuth` clears the old account's data.
- No address bar. The window opens on the overview, maximized the first time and
  then as it was left. Opening the app twice shows the open window.

**Speed:** the website and the Windows app use the phone's dark theme (owner,
31 Dec 2026: performance matters, the Glass theme doesn't). Glass blurred and
redrew most of the window about 25 times a second. The chat test prints `SPEED`
lines and checks that a resting page draws nothing.

## Extras

- Keys: Ctrl+N what the page adds (a sale on the overview, sales and team),
  Ctrl+F search, F5 refresh, Esc closes a form or clears the search. A form in
  which something was pressed asks first.
- A receipt never shows the cost, the profit or the list price. PDFs use Windows'
  Arial, because PDF's own fonts have no Urdu. Lists are saved as shown, with
  the page's dates, search and filters.
- The Excel file is read here, without a package for it: the first sheet, columns
  found by their headings (also the ones of the app's own export). It follows the
  rules of the product form, shows what will be added first, and never changes a
  product that is already there.
- Windows silently drops scheduled reminders of an app that never showed a
  notification, so the first one on a PC starts with "Reminders are on". The test
  checks Windows' own list. Windows keeps the reminders, so they appear while the app is closed, but not
  while the PC is off. Planners changed on the phone are scheduled the next time
  the app is open.

## Chat

- The phone's screens, not copies. `showChat` (`chat_common.dart`) opens a chat
  on both: a new screen on a phone, `DesktopExtras.chats` here.
- The server keeps messages for 30 days, so a PC starts with the last 30. From
  then on it keeps its own history, per account, like a phone. "Delete for me"
  and "Clear chat" count for this PC only.
- Windows has no push messages: new ones are announced only while the app runs.
- Fixed in the shared code (31 Dec 2026, with the owner's yes): a new message of a
  closed chat wasn't fetched until the chat was opened. Phones get this with the
  next Android release.
- Block and unblock (1 Jan 2027, with the owner's yes), in a chat's menu. Each
  person adds or removes only themselves in the chat's `blockedBy`. While it has
  anyone in it, `firestore.rules` refuses new and edited messages from both, and
  `startCall` refuses calls. It's lost if the two stop sharing a business, since
  the server then deletes the chat. Live once the owner has run `firebase deploy
  --only firestore:rules,functions:startCall`; before that, "Block" says it
  couldn't. Phones get the button with the next Android release.
- Not here: calls, the camera, the backup on Google Drive. Voice messages stop at
  6 minutes, because a PC's recording is bigger and 5 MB is the limit.
- `video_compress` has no Windows side, so `media_tools.cpp` answers its channel
  with Windows' own media functions.
- Files from others never go through a command line, where a name like `a&b.pdf`
  would run a command (`open_filex` does that). They are marked as coming from
  the internet, so Office opens them in its protected mode.

## Updates

As in Raza. The app looks for `update.json` in the GitHub release `windows` when
it opens, every six hours, and when the icon in the top bar is pressed. It asks
first; only after "Update now" does it download the installer, check its
checksum, close, and let the installer replace and reopen it. A release of its
own, because GitHub's "latest" one is always Android's. A commit that starts with
`publish windows:` publishes a version once all tests pass; other commits only
build it. Windows Firewall asks nothing, because the app never waits for
connections from outside.

The owner approved the public release on 30 Dec 2026: anyone with the link can
download the installer, but needs an account to sign in.

## Microsoft Store

Built and submitted on 31 Dec 2026, at the owner's request. Version 1.0.52 was
released by 1 Jan 2027: https://apps.microsoft.com/detail/9NZXJJRMGW5V
1.0.56 was the first version sent there automatically, released the same day.
`apps/windows/store/LISTING.md` has everything to fill in, and `pack.sh` makes the
package from the same build as the installer's.

- The app knows that it is the Store's copy by the `AppxManifest.xml` next to it
  (`store_copy.dart`). Then `StoreUpdates` replaces `InstallerUpdates`: Windows
  looks, asks and installs (`store_updates.cpp`).
- `publish windows:` sends a version to the Store too, once the `STORE_*` secrets
  are set.
- Public in the Store, the owner's choice (31 Dec 2026).
- Versions start with 1.0 since then, because the Store takes none that start
  with 0.
- A reminder's click has an id of its own there, so both copies can be on one PC.
- On a PC with the installer's version, the Store's copy goes on with that
  version's data. On a clean PC its data is in the package's own folder, and goes
  when it is uninstalled.
- Without the Google key a build has no Google button.
- Tests: the workflow's job `store` installs the package next to the installer's
  copy and runs Microsoft's own certification kit. An update from the Store can
  only be tried once the app is in it.
- Risk: Store policy 10.14 wants a company account for apps that need people's
  financial information. This one only records what is typed in; Microsoft decides.
- The privacy page is `web/privacy.html`. It needs a "publish web:" to be live.

## Development plan

| Stage | What | Status |
|---|---|---|
| 0. Trial | Is Firebase reliable on Windows? Offline storage, installer | Done |
| 1. Same as the website | Sign-in, overview, sales, products, expenses, ledger, events, projects with releases, profile, export, pictures, offline | Built |
| 1b. Google sign-in | Built and tested without Google; needs the OAuth client | Waits for the owner |
| 2. Daily use | Update icon, one copy at a time, remembered window size (built); installer signing | Signing waits for the owner |
| 3. Desktop extras | Shortcuts, PDF receipts and reports, products from Excel, savings reminders | Built |
| 4. Chat | The phone's chat, without calls | Built |

Needed from the owner, none of it blocking stage 1:

1. A "Desktop app" OAuth client in Google Cloud. Its id goes in the GitHub
   variable `GOOGLE_DESKTOP_CLIENT_ID`, its secret in the GitHub secret
   `GOOGLE_DESKTOP_CLIENT_SECRET`.
2. Whether to pay for a signing certificate. Without one, Windows warns about an
   unknown publisher at installation.

## Step 1: trial (30 Dec 2026)

Sign in with email, see the latest sales and expenses, add more with the
phone's forms, work offline, upload later. Its screens are gone; what it
answered still counts.

Is Firebase reliable enough on Windows? Tested on GitHub's Windows machines
against local servers with the real `firestore.rules`:

- cloud_firestore 6.10.2 closed the app in 2 of about 18 runs, when a sale and
  an expense were uploaded at the same moment: its Windows code shared the
  list of transactions between threads without a lock.
- 7.3.0 has that lock. With it, the same test passed 48 of 48 times, and 480
  quick uploads arrived once each. Only `apps/windows` overrides the version;
  remove that when the phone app moves to Firebase 7 too.

firebase_storage's Windows library is not used at all (30 Dec 2026). One start of
the app closed by itself once pages asked it for profile photos. It answers the
app from a background thread, which Flutter doesn't allow; cloud_firestore 7
fixed that, firebase_storage hasn't, up to 14.2.0. `CloudFiles`
(`apps/windows/lib/files`) makes the website's requests instead. firebase_auth
7.2.0 has the same weakness but never failed in the repeated tests; if it does,
look there first. After the change, 86 of 86 starts on Windows passed (41 of them
the reopening that had failed). The one crash left no report, so the cause is
likely, not proven.

Found and fixed in the shared code: something added, edited or deleted at the
very moment a sync ended could be missing, old or back in the list until the
next refresh. Expenses, ledger, projects and events now save before they show,
as sales do, and a sync shows what's in the cache at its end
(`test/providers/save_before_show_test.dart`).
Also fixed there: an edit made while a sync was storing its cloud copies, or
while its upload failed, could be overwritten by the older copy. Cloud copies
now go through `LocalCacheManager.saveFromCloud`, which never touches rows with
changes to upload.

## Testing plan

| What | How | When |
|---|---|---|
| Pages at four window sizes, roles, forms, figures | `flutter test test` (`test/web`) | Every push |
| Parts only Windows has | `flutter test test` in `apps/windows` | Every push |
| Every page on real Windows, saving, offline, restart, upload once, sign-out clears the PC | `integration_test/run.sh 1 2`, local servers with the real `firestore.rules` | Every push |
| Chat with someone else: text, photo, document, video, voice, notification | `integration_test/run.sh chat`, same servers | Every push |
| Looks like the website | That test and the install step put pictures in the log (`PAGE`, `PICTURE`) to compare | When the look changes |
| Updates itself from an older version, crashes nowhere, needs no firewall permission | `integration_test/update.ps1` | Every push |
| Installs, opens, stays open; one window, its size and place | Install step of the workflow, `integration_test/window.ps1` | Every push |
| Rare crashes | `[stress]` in the commit message | After a Firebase update |
| Live account, pictures, export, PDF, a real network cable | By hand, in the business "Web test" | Before each stage is called done |

By hand, for stage 1:

1. Install over the older version; it still opens signed in.
2. Compare each page with the website side by side.
3. In "Web test": add, edit and delete a sale, a product and an expense; see them
   on the phone.
4. Turn the internet off, add a sale, close and open the app: it's still there,
   with "On this PC". Turn it on: it reaches the phone once.
5. Export a table, save a project as PDF, change the profile picture.
6. Sign out and in again.

`.github/workflows/windows.yml` runs on every push that touches the app:
it never touches the live project.
