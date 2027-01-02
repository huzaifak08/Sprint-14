# Microsoft Store listing

Everything to fill in at https://partner.microsoft.com/dashboard for the Windows app. Store ID
`9NZXJJRMGW5V`. First submitted on 31 December 2026, version 1.0.52, and
released by 1 January 2027: https://apps.microsoft.com/detail/9NZXJJRMGW5V

## Updates

A commit that starts with `publish windows:` also sends its version to the Store
(`.github/workflows/store.yml`), with the listing of the version before it. Microsoft then checks it,
which can take a few days. While it still checks another version, the upload fails: use "Re-run failed
jobs" on the run's page later. Without the secrets below nothing is sent.

**Set up once.** The login in Partner Center from the owner's other app (Raza) works here too.

1. Account settings > User management > Microsoft Entra applications: open that application, with the
   role **Manager**, and add a new key for this repository. It is shown only once.
2. In GitHub, this repository's Settings > Secrets and variables > Actions, add:

| Secret | Value |
| --- | --- |
| `STORE_TENANT_ID` | Tenant ID, shown next to the application |
| `STORE_CLIENT_ID` | Client ID of the application |
| `STORE_CLIENT_SECRET` | The key |
| `STORE_SELLER_ID` | Seller ID, in Account settings > Legal info > Developer |

3. Push a change of `store.yml`: it checks the sign-in and sends nothing.

The key expires. Then add a new one and replace `STORE_CLIENT_SECRET`. Never put these values in a file
here or in a chat: with them, anyone can change the app in the Store.

The package is `digital-munshi-store.msix`, under "Artifacts" on the page of a run of the workflow
"Windows app". Nobody can install it before the Store has signed it.

## The name

**Digital Munshi** is reserved (31 Dec 2026). The name and publisher in `AppxManifest.xml` are the ones
in Partner Center, under Product management > Product identity. Never change them.

## Availability

- **Markets:** all. **Price:** free.
- **Visibility:** public, and discoverable in the Store, as Raza. Anyone can install it, but needs an
  account to sign in.

## Properties

- **Category:** Business.
- **Does it access, collect or transmit personal information:** Yes.
- **Privacy policy:** https://digitalmunshi.huzaifakhan.com/privacy.html
- **Website:** https://digitalmunshi.huzaifakhan.com
- **Support:** https://github.com/huzaifak08/Sprint-14/issues

## Age ratings

It is a business tool. People in the same business can chat and send each other files: yes to users
interacting and sharing content. The chat's rules, and how to report someone, are on the privacy
page. No violence, sex, gambling, drugs, purchases, advertising or location sharing.

## Packages

**Why `runFullTrust` is needed**

> Digital Munshi is a desktop app made with Flutter, which makes Win32 programs. Win32 desktop apps
> need runFullTrust to run from an MSIX package.

## Store listing (English)

**Description**

> Digital Munshi keeps the books of a small shop: sales, products, stock and expenses, together with
> your own ledger.
>
> It works without internet. Everything is saved on your PC first and goes to your account when you
> are online again, so your phone, the website and this app show the same figures.
>
> Add the people you work with and choose what each of them may see and change.
>
> You need a Digital Munshi account, which you can create in the app. The app records what you type in.
> It takes no payments and does not connect to your bank.

**Features**

> - Sales, profit, expenses and stock at a glance
> - Works offline and sends your changes later
> - Products from an Excel file
> - Receipts and reports as PDF
> - Your own ledger and shared event expenses
> - Chat with the people of your business
> - Reminders for planned payments

**Images** (in `pictures`): `1-overview.png`, `2-sales.png`, `3-products.png`, `4-ledger.png`, and
`logo-300.png` as the 1:1 app tile icon.

## Notes for certification

Make a new account for the testers, with a business that has only made-up data. Write its email and
password in place of EMAIL and PASSWORD, only in Partner Center. Never here: this repository is public.

> Sign in with the test account: EMAIL and PASSWORD
> 1. The dashboard shows the figures of a made-up shop.
> 2. Sales > Record sale: add a product and save. The sale appears in the list.
> 3. Turn off the internet and record another sale. It is saved, and uploads when you are online.
> To make a new account instead: Create account, then open the link in the email.
> The microphone is only used to record a voice message under Chats.
