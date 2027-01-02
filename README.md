<p align="center">
  <img src="apps/windows/store/pictures/logo-300.png" alt="Digital Munshi icon" width="96" height="96">
</p>

<h1 align="center">Digital Munshi</h1>

<p align="center">
  The books of your shop, your own money and shared expenses, in one simple app.<br>
  On your phone, your PC and the web. Free, without ads.
</p>

<p align="center">
  <img src="apps/windows/store/pictures/1-overview.png" alt="The dashboard with sales, net profit, expenses and stock of a shop" width="98%">
</p>
<p align="center">
  <img src="apps/windows/store/pictures/2-sales.png" alt="The list of sales with the profit of each" width="49%">
  <img src="apps/windows/store/pictures/4-ledger.png" alt="The personal ledger with income, expenses and balance" width="49%">
</p>

Record a sale and your stock, profit and reports follow. Add the people you work with, and choose what each of
them may see and change. A “munshi” (منشی) is the person who keeps the accounts. The pictures show made-up data.

## Download

<p>
  <a href="https://digitalmunshi.huzaifakhan.com"><img src="docs/readme/open-website.svg" alt="Open the website" height="53"></a>
  <a href="https://apps.microsoft.com/detail/9NZXJJRMGW5V"><img src="docs/readme/microsoft-store.svg" alt="Download from Microsoft Store" height="53"></a>
  <a href="https://github.com/huzaifak08/Sprint-14/releases/tag/windows"><img src="docs/readme/github.svg" alt="Download the installer from GitHub" height="53"></a>
</p>

| | What it is for |
|---|---|
| **Website** | Your books in any browser. Nothing to install, but it needs internet |
| **Microsoft Store** | The Windows app. It works offline and updates through the Store |
| **GitHub** | The Windows app without the Store. Take the newest `setup.exe`. Windows may warn you, because it is not signed |
| **Android** | The phone app, with chat and calls. No download here yet: [build it yourself](#android-app) |

The Windows app needs Windows 10 (version 1809) or newer. All of them use the same account and show the same figures.

You need an account, and for now new accounts are created in the Android app only.

## Features

**Your shop**

- **Sell** several products in one sale, by piece or by length. Stock goes down by itself
- **See your profit** after costs and expenses, by day, month or year
- **Keep an eye on stock**, and see what is running low
- **Work as a team**: give each person a role, and hide costs and profit from who shouldn’t see them
- **Bring products from Excel**, and save receipts and reports as PDF, in the Windows app

**Your own money**

- **Ledger** of what you earn and spend, with categories, search and filters
- **Events** for trips, hostels and family functions: collect a pool, split each cost, and see who should pay whom
- **Savings plans** with reminders in the phone and Windows apps

**Every day**

- **Keep working without internet** on phone and Windows. Everything goes to your account when you are online again
- **Chat** with your team in the phone and Windows apps, with photos, videos, files and voice messages
- **Call** each other in the phone app
- **Lock the phone app** with your fingerprint, face or PIN

## Privacy

- No ads and no tracking
- Your data is in Google Firebase, encrypted on its way there. Only you and the people you add can open it in the app
- Calls go through [LiveKit](https://livekit.io) and are not recorded
- You can delete your account, with its data, in the phone app

Read the [full privacy policy](https://digitalmunshi.huzaifakhan.com/privacy.html).

## Build

You need [Flutter](https://flutter.dev) 3.47.9. First get the code. The newest is on the branch `staging-ai`:

```
git clone -b staging-ai https://github.com/huzaifak08/Sprint-14.git
cd Sprint-14
flutter pub get
```

These builds use **our live server**, so what you enter is saved for real. To use your own, see
[Run your own](#run-your-own).

### Android app

```
flutter run
```

### Website

`KEY` is the public `apiKey` in [this file](https://digitalmunshi.huzaifakhan.com/__/firebase/init.json).

```
flutter run -d chrome -t lib/web/main_web.dart --dart-define=FIREBASE_WEB_API_KEY=KEY
```

### Windows app

You also need Visual Studio with “Desktop development with C++”.

```
cd apps/windows
flutter pub get
flutter run -d windows --dart-define=FIREBASE_WEB_API_KEY=KEY
```

[More about the Windows app](https://github.com/huzaifak08/Sprint-14/blob/staging-ai/docs/WINDOWS_PLAN.md).

### Tests

```
flutter test test
```

The server’s tests need Node.js 22, and Java 21 for the last one. They never touch real data:

```
cd functions
npm install
npm test
npm run test:rules
```

## Run your own

1. Make a [Firebase](https://firebase.google.com) project with sign-in, Firestore, Storage and Functions.
2. Replace our project’s settings with yours: `.firebaserc`, `android/app/google-services.json`,
   `lib/web/web_firebase_options.dart` and the project names in `.github/workflows`.
3. Deploy the rules and functions: `firebase deploy --only firestore,storage,functions`.
4. For calls, follow [CALLS_SETUP.md](https://github.com/huzaifak08/Sprint-14/blob/staging-ai/CALLS_SETUP.md).

## What is where

On the branch `staging-ai`:

- `lib`: the phone app, and what all three apps share. `lib/web` is the website
- `apps/windows`: the Windows app, with its [Store listing](https://github.com/huzaifak08/Sprint-14/blob/staging-ai/apps/windows/store/LISTING.md)
- `functions`: the server part. It keeps stock and profit right, sends notifications and connects calls
- `firestore.rules`, `storage.rules`: who may read and change what
- `mcp-server`: connects Claude to the owner’s list of app projects
- `docs`: plans and decisions. Steps for an Android release are in [RELEASE.md](https://github.com/huzaifak08/Sprint-14/blob/staging-ai/RELEASE.md)

## Built with

- [Flutter](https://flutter.dev) for all three apps, with [Riverpod](https://riverpod.dev) and SQLite
- [Firebase](https://firebase.google.com) for accounts, data, files and notifications
- [LiveKit](https://livekit.io) for calls
