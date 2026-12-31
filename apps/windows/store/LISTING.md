# Microsoft Store listing

Everything to fill in at https://partner.microsoft.com/dashboard for the Windows app. Not submitted
yet.

The package is `digital-munshi-store.msix`, under "Artifacts" on the page of a run of the workflow
"Windows app". Nobody can install it before the Store has signed it.

## First: the name

New product > MSIX or PWA app, and reserve **Digital Munshi**. Then open Product management >
Product identity. These three must be the same as in `AppxManifest.xml`, or the upload is refused:

| In Partner Center | In the package now |
| --- | --- |
| Package/Identity/Name | `huzaifak08.DigitalMunshi` (a guess, from how the other app is called) |
| Package/Identity/Publisher | `CN=49E03A56-04E9-4ACD-80CF-CA751CB5F272` |
| Package/Properties/PublisherDisplayName | `huzaifak08` |

## Availability

- **Markets:** all. **Price:** free.
- **Visibility:** *Private audience*, a group with the Microsoft account emails of the team. It can
  become public later, but a public app can't become private.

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
> You need a Digital Munshi account. Create it in the Android app. The app records what you type in.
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
> New accounts are created in our Android app, so this app has no sign-up.
> The microphone is only used to record a voice message under Chats.
