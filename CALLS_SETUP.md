# Calls: LiveKit setup

1:1 audio calls use LiveKit for the audio and our Cloud Functions for
everything else (who may call, ringing, busy, timeouts, the call entry in
chat). Only the server knows the LiveKit keys; the app only ever gets a
short-lived token for one call's room.

## 1. LiveKit project

1. Sign in at https://cloud.livekit.io and create a project (free Build plan).
2. Note the project URL: `wss://<project>.livekit.cloud`.
3. **Settings → Keys → Create key.** Keep the API key and secret safe (your
   password manager). Never put them in the app, the repo or a chat.

Self-hosting later: run the open-source `livekit-server`, then set the three
secrets below to its URL and keys. The code uses only what both offer
(tokens, rooms, signed webhooks).

## 2. Secrets (Firebase Secret Manager)

From the repo root; each asks for the value at a hidden prompt:

```
firebase functions:secrets:set LIVEKIT_URL
firebase functions:secrets:set LIVEKIT_API_KEY
firebase functions:secrets:set LIVEKIT_API_SECRET
```

Changing a secret later needs a redeploy of the call functions:
`firebase deploy --only functions`.

## 3. Deploy

```
firebase deploy --only firestore:rules,firestore:indexes,functions
```

This creates the call functions (`startCall`, `answerCall`, `declineCall`,
`cancelCall`, `endCall`, `callTimeout`, `livekitWebhook`, `sweepCalls`) and the
TTL policy that deletes call docs after 30 days. The first deploy may ask to
enable the Cloud Tasks API (used for the 30-second ring timeout).

## 4. Webhook

In LiveKit: **Settings → Webhooks → Add**, URL:

```
https://us-central1-sprint14-d3ab2.cloudfunctions.net/livekitWebhook
```

and choose the same API key for signing. Events signed with any other key
are refused (401). This is how a call ends when a phone dies, loses its
network or the app is killed.

## How a call works

- `calls/{callId}`: the call's state (`ringing`, `accepted`, then one of
  `declined`, `cancelled`, `missed`, `busy`, `ended`, `failed`). Only the
  functions write it; the two people may read it.
- `callLocks/{uid}`: who is in a call. Server-only. Gives "busy" and lets two
  people calling each other at once land in the same call.
- The ring lasts 30 s (`functions/src/calls/constants.js`, kept equal to the
  app's). A Cloud Task then marks an unanswered call missed; `sweepCalls`
  (every 5 minutes) closes anything that slipped through.
- When a call finishes, the server writes a `call` message into the chat
  (`chats/{chatId}/messages/{callId}`), so it syncs, backs up and disappears
  like any message. A missed call counts as unread but has its own push.
- Pushes (data only, Android): `call.ring`, `call.stop`, `call.missed`.

## Tests

```
cd functions
npm test             # state machine, previews, token and webhook signature
npm run test:calls   # the call functions on the Firestore emulator
npm run test:rules   # who can read and write calls
```

The emulator needs Java 21+ (e.g. Android Studio's bundled JBR:
`JAVA_HOME="C:/Program Files/Android/Android Studio/jbr"`).

## Two-phone checklist

Two Android phones (A and B), signed in as two people who share a business
and have a chat. Debug builds are enough. Tick each on both a recent phone
and, if possible, an Android 10–12 one.

**Calling with the app open**
- [ ] A calls B: A sees "Calling…", then "Ringing…" once B's phone rings
      (ringtone, vibration as set). The call screen is centred.
- [ ] B answers: both talk, the timer matches on both, earpiece by default.
- [ ] Mute, speaker, and with a Bluetooth headset or wired earphones: the
      audio button lists them, switching works, connecting Bluetooth mid-call
      moves the call to it.
- [ ] Phone at the ear on earpiece: screen goes off, comes back away from it.
- [ ] A hangs up: both see "Call ended · m:ss"; entries "Outgoing call ·
      m:ss" (A) and "Incoming call · m:ss" (B) appear in the chat.
- [ ] B declines: A sees "Declined" with Call again; B's chat says "Declined call".
- [ ] No answer for 30 s: A sees "No answer"; B gets "Missed voice call" with
      a Message button that opens the chat; B's unread count goes up.
- [ ] A cancels while ringing: B stops ringing and sees "Missed voice call".
- [ ] Tap a missed-call entry: "Call Sara?" then calls.

**App in the background, closed, or phone locked (on B)**
- [ ] App in background: the incoming call notification with Answer/Decline.
- [ ] App swiped away: still rings; Answer opens the call and talks.
- [ ] Phone locked: full-screen call over the lock screen; Decline from there.
- [ ] Silent mode and Do Not Disturb: no sound (vibration per the phone).
- [ ] During a call, go home: the ongoing-call notification with its timer and
      Hang up; Hang up ends the call on both.

**Minimise**
- [ ] Back during a call: the green "Ongoing call · 02:14" bar shows on every
      screen; tap returns to the call.
- [ ] Call ends while minimised: the bar goes; after "No answer" or
      "Declined" the call screen comes back with Call again.

**Edge cases**
- [ ] B already on a WhatsApp or normal phone call: A gets "Busy on another call".
- [ ] B in another app call: A gets "Busy on another call".
- [ ] A and B call each other at the same moment: one call, both talking.
- [ ] B signed in on two phones: both ring; answering on one stops the other.
- [ ] B offline (airplane mode): A sees "Calling…" (not "Ringing…") for
      30 s, then "No answer";
      B gets the missed call when back online (if within the push TTL).
- [ ] Turn Wi-Fi off mid-call on mobile data: "Reconnecting…" then back. Off
      for good (airplane mode): "Connection lost." after about 20 s.
- [ ] A normal phone call comes in during an app call and is answered: the app
      call ends on both.
- [ ] Kill A's app mid-call: B's call ends within about 20 s.
- [ ] Sign out on A during a call: the call ends on B first.
- [ ] A leaves the business they share with B during a call: the call ends.
- [ ] Delete A's account during a call: the call ends on B.
- [ ] Call buttons don't show on an iPhone or in an archived chat.

