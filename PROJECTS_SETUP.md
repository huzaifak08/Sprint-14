# Projects: stages, reminders and the Claude email watcher

The owner-only Projects screen tracks each client app through its stages:

```
Account created → App submitted → Closed testing → Production applied
  → Production access granted → Released to production → IARC received
```

- **Production applied** and **Released to production** are marked by hand
  (a button on the project, or **Mark as applied** on the day-14 reminder).
- **Production access granted** and **IARC received** are marked by a
  scheduled Claude task that reads Google's and IARC's emails. Each stage can
  also be set or corrected by hand (tap it on the project).
- The IARC date is the project's end date.

## Reminders

`projectReminders` runs daily at 10:00 Pakistan time and pushes to the owner:

| When | Notification |
|---|---|
| Closed testing day 13 | Tomorrow is the last testing day |
| Closed testing day 14 | Apply for production access (with **Mark as applied**) |
| From the 2nd release's planned day, daily until it's recorded (day 14 at the latest) | Upload the 2nd release today |
| From closed testing day 12, the same for the 3rd release | Upload the 3rd release today |
| 7 days after release without IARC (then every 7 days) | IARC not received yet |

The testing day is entered as "today is day N"; the app works out the start
(today − (N − 1)) and day 14 from it. Enter it again any time to correct it.

## Closed testing releases (phone app)

Each project has at most 3 releases: the main one and two updates. Tap one
under **Releases** on the project to record, correct or undo it.

- The 3rd is always planned for day 12, the 2nd halfway between the day entered
  and day 12, rounded down (day 3 → day 7). The plan stays as days pass; it's
  made again only when the testing start is corrected before the 2nd release.
- From day 11 there is no free day in between, so the app asks.
- If both are due, only the 2nd is reminded of. Release reminders stop once the
  project leaves closed testing.
- The website doesn't show releases, and editing a project there keeps them.

Stored in the project's `releases` field: `done` (number, date, versionName,
versionCode), `secondDay`, `secondDayFor` (the testing start it was planned
for) and `updatedAt`.

Claude can record releases too, through the connector in
[mcp-server](mcp-server/README.md).

## 1. Secret

The endpoint the Claude task calls is protected by a key. Generate one and
store it (hidden prompt; paste the key):

```
node -e "console.log(require('crypto').randomBytes(32).toString('base64url'))"
firebase functions:secrets:set PROJECTS_API_KEY
```

Keep the key in your password manager: the Claude task needs it too (step 4).

## 2. Deploy

```
firebase deploy --only functions:projectReminders,functions:projectEmails
```

Endpoint: `https://us-central1-sprint14-d3ab2.cloudfunctions.net/projectEmails`

It only ever returns app names, package names, client addresses and stages:
never passwords, keystore passwords or backup codes.

Check it:

```
curl -s -X POST https://us-central1-sprint14-d3ab2.cloudfunctions.net/projectEmails \
  -H "Authorization: Bearer <key>" -H "Content-Type: application/json" \
  -d '{"action":"waiting"}'
```

## 3. Forwarding (once per client Gmail account)

Each client account forwards Google Play's and IARC's emails to
huzaifa.uno@gmail.com, the inbox the Claude task reads.

1. Sign in to the client's Gmail → **Settings → See all settings →
   Forwarding and POP/IMAP → Add a forwarding address** →
   `huzaifa.uno@gmail.com`.
2. Gmail sends a confirmation email to huzaifa.uno@gmail.com: open the link
   in it (or enter its code in the client's settings).
3. Back in the client's settings: **Filters and Blocked Addresses → Create a
   new filter**:
   - **Has the words:**
     `subject:"Google Play production access" OR from:noreply@globalratings.com`
   - **Create filter → Forward it to** `huzaifa.uno@gmail.com` (leave
     forwarding itself off, so only these emails are forwarded).
4. Fill in the project's **Package name** in the app: Google's email is
   matched on it.

Forwarded emails keep the client's address as "To", which tells two apps with
the same name apart in IARC's emails.

## 4. The scheduled Claude task

A Claude cloud scheduled task runs every 3 hours with the Gmail connector. Its
cloud environment needs the key as the environment variable
`PROJECTS_API_KEY` (claude.ai → Claude Code → environment settings).

The task's instructions:

```
Check for Google Play production-access and IARC emails for Digital Munshi
projects.

1. POST {"action":"waiting"} to
   https://us-central1-sprint14-d3ab2.cloudfunctions.net/projectEmails
   with headers "Authorization: Bearer $PROJECTS_API_KEY" and
   "Content-Type: application/json". If "projects" is empty, stop: do
   nothing else and send no notification.

2. In Gmail, search for emails without the label DM/processed:
   a. subject:"granted Google Play production access" newer_than:30d
   b. from:noreply@globalratings.com subject:"IARC Live Rating Notice" newer_than:30d

3. For each email, POST to the same URL:
   a. Production access: the body says "...for your app <Name>
      (<package.name>)...". Send
      {"action":"report","type":"productionAccess","packageName":"<package.name>",
       "emailDate":"<email date, ISO 8601>","messageId":"<Gmail message id>"}
   b. IARC: read "Product Title" and "Storefront" from the body, and the
      original To address. Send
      {"action":"report","type":"iarc","appName":"<Product Title>",
       "storefront":"<Storefront>","to":"<To address>",
       "emailDate":"<email date, ISO 8601>","messageId":"<Gmail message id>"}

4. Add the label DM/processed (create it if missing) to every email the
   endpoint answered, whatever the status. Leave an email unlabelled only
   when the request itself failed (network error, 5xx), so the next run
   tries again.

5. Send me one push notification summarising the run, only if something
   needs me:
   - status "updated": "<appName>: production access granted" or
     "<appName>: IARC received", marked in Digital Munshi.
   - status "early" (IARC before production access was marked), "ambiguous"
     or "no-match" (and the email looked like one of my projects): say
     which email and that it needs me to set the stage by hand.
   - "already" and "not-google-play": say nothing.
   Never include passwords or any other project details beyond the app name.
```

## Testing a report by hand

```
curl -s -X POST https://us-central1-sprint14-d3ab2.cloudfunctions.net/projectEmails \
  -H "Authorization: Bearer <key>" -H "Content-Type: application/json" \
  -d '{"action":"report","type":"productionAccess","packageName":"com.tippora.app","emailDate":"2026-12-25T16:42:00Z"}'
```

Statuses: `updated`, `already`, `early`, `no-match`, `ambiguous`,
`not-google-play`, `bad-report`.
