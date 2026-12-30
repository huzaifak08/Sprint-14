# Digital Munshi connector

A private MCP server that lets Claude see the owner's client projects and update
their stage, testing day and closed testing releases. It reads and writes the
same Firestore documents as the phone app.

```
Claude → /mcp (this server, Cloud Run) → Firestore → phone app
```

- **Only the owner.** Every request needs a token made for this server, and the
  Firebase account behind it is checked each time (user ID, verified email).
- **No secrets.** Passwords, keystore passwords, backup codes and client emails
  are never read from Firestore (`FIELDS` in `src/projects.ts`).
- **No deleting**, no bulk changes, no raw queries.
- **Logged.** Each change is saved with old and new values in
  `mcpChanges/{uid}/entries`; sign-ins are in `mcpAuth`, as hashes. The app can't
  read either.

| Tool | |
|---|---|
| `list_projects` | Filter by active or finished, search by name or package, in pages |
| `get_project` | By ID or exact package name |
| `set_testing_day` | "Today is day N"; plans the 2nd release |
| `record_release` | Release 1, 2 or 3, optionally with the testing day |
| `update_project_stage` | Set or clear a stage |
| `list_recent_changes` | Changes made through Claude |

The release rules are described in [PROJECTS_SETUP.md](../PROJECTS_SETUP.md).

## Run and test locally

Needs Node 24+, the Firebase CLI and Java 21+. Everything runs on the emulators
with the project `demo-munshi`, never on live data.

If `java -version` shows less than 21, use Android Studio's for this terminal
(PowerShell):

```powershell
$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
$env:Path = "$env:JAVA_HOME\bin;$env:Path"
```

```
cd mcp-server
npm install
npm run check   # types
npm test        # the release rules, then the server on the emulators
npm run demo    # a local server with two example projects
```

`npm run demo` prints the MCP Inspector command to run in a second terminal.

## Environment variables

See [.env.example](.env.example). `COOKIE_KEY` is the only secret.

| Name | |
|---|---|
| `PUBLIC_URL` | The server's own address, without a slash at the end |
| `OWNER_UID`, `OWNER_EMAIL` | The only account allowed in |
| `GOOGLE_CLOUD_PROJECT` | The Firebase project |
| `FIREBASE_API_KEY` | The public web API key, for the sign-in page |
| `COOKIE_KEY` | Signs the sign-in cookies, 32 characters or more |
| `EXTRA_REDIRECT_URIS` | Optional extra callback addresses |

## Deploy (PowerShell)

**Cost** (checked 30 Dec 2026): Cloud Run's free amount per month is 180,000
vCPU-seconds, 360,000 GiB-seconds and 2 million requests, far more than one
person uses. It runs only while used (`--min-instances 0`) and never more than
one at a time. Possible small charges: about $0.06 a month if the billing account
has more than 6 secrets, and about $0.10 per GB a month for stored images above
0.5 GB. Prices: [Cloud Run](https://cloud.google.com/run/pricing),
[secrets](https://cloud.google.com/secret-manager/pricing),
[images](https://cloud.google.com/artifact-registry/pricing).

Run these from `mcp-server`. First, once:

```powershell
gcloud auth login
$P = "sprint14-d3ab2"
$SA = "digital-munshi-mcp@$P.iam.gserviceaccount.com"

gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com secretmanager.googleapis.com --project $P

# The server's own account: Firestore, and looking up the owner's login
gcloud iam service-accounts create digital-munshi-mcp --project $P
gcloud projects add-iam-policy-binding $P --member "serviceAccount:$SA" --role roles/datastore.user --condition None
gcloud projects add-iam-policy-binding $P --member "serviceAccount:$SA" --role roles/firebaseauth.viewer --condition None

node -e "require('fs').writeFileSync('cookie.tmp', require('crypto').randomBytes(32).toString('base64url'))"
gcloud secrets create MCP_COOKIE_KEY --data-file=cookie.tmp --project $P
Remove-Item cookie.tmp
gcloud secrets add-iam-policy-binding MCP_COOKIE_KEY --member "serviceAccount:$SA" --role roles/secretmanager.secretAccessor --project $P
```

Then, now and for every update:

```powershell
$P = "sprint14-d3ab2"
$URL = "https://digital-munshi-mcp-911681711269.us-central1.run.app"
$OWNER_UID = "..."     # Firebase console > Authentication > Users > User UID
$OWNER_EMAIL = "..."   # the same account's email
$API_KEY = "..."       # Firebase console > Project settings > General > Web API key

gcloud run deploy digital-munshi-mcp --source . --project $P --region us-central1 `
  --service-account "digital-munshi-mcp@$P.iam.gserviceaccount.com" `
  --allow-unauthenticated --min-instances 0 --max-instances 1 --memory 512Mi --cpu-boost `
  --set-secrets "COOKIE_KEY=MCP_COOKIE_KEY:latest" `
  --set-env-vars "PUBLIC_URL=$URL,OWNER_UID=$OWNER_UID,OWNER_EMAIL=$OWNER_EMAIL,GOOGLE_CLOUD_PROJECT=$P,FIREBASE_API_KEY=$API_KEY"
```

`--allow-unauthenticated` lets Claude reach the address; the server itself refuses
everyone but the owner.

After the first deploy:

1. Check it: `curl.exe "$URL/health"` answers `{"ok":true}`, and
   `curl.exe -i --json "{}" "$URL/mcp"` answers `401`.
2. For Google sign-in, add `digital-munshi-mcp-911681711269.us-central1.run.app` in
   Firebase console → Authentication → Settings → Authorized domains.
3. Optional: let Firestore delete expired sign-ins by itself:
   `gcloud firestore fields ttls update expiresAt --collection-group=mcpAuth --enable-ttl --project $P`

## Connect Claude

1. Open <https://claude.ai/customize/connectors> → **+ Add** → **Add custom
   connector**.
2. URL: `https://digital-munshi-mcp-911681711269.us-central1.run.app/mcp`, then
   **Continue**.
3. Name it **Digital Munshi**. Sign-in method: **OAuth** → **Your own OAuth
   client**. Client ID `digital-munshi`, no secret.
4. **Add**, then connect: sign in with the Digital Munshi account and approve.

**Claude Code (VS Code):** nothing more to do when it is signed in with the same
claude.ai account (not an API key). Start a new session and type `/mcp`: the
connector is listed there.

Without claude.ai, add it to Claude Code directly, then sign in from `/mcp`:

```
claude mcp add --transport http --scope user --client-id digital-munshi --callback-port 8765 digital-munshi https://digital-munshi-mcp-911681711269.us-central1.run.app/mcp
```

Access lasts an hour and is renewed by itself. Signing in again is needed after 90
days without use, or a year at most.

Claude's instructions for each client app: [CLIENT_CLAUDE_MD.md](CLIENT_CLAUDE_MD.md).

## Revoke access

- **Normally:** <https://claude.ai/customize/connectors> → the connector → its menu →
  **Remove**. Added directly: `claude mcp logout digital-munshi`, then
  `claude mcp remove digital-munshi`.
- **At once, everywhere** (deletes every sign-in; projects and the log stay):
  `gcloud auth application-default login`, then `npm run revoke -- sprint14-d3ab2`.
- **Switch the server off:**
  `gcloud run services delete digital-munshi-mcp --region us-central1 --project sprint14-d3ab2`

## Adding a tool

1. Register it in `src/tools.ts` with a strict input schema, an output schema and
   `READ`, `WRITE` or `REPLACE`.
2. Change projects only through `ProjectStore.change`: it runs in a transaction,
   writes only what differs, sets `updatedAt` and `stage`, and logs the change.
3. A new field to read goes in `FIELDS`. Never add a password, keystore password,
   backup codes or a client's email.
4. Release rules are also in `lib/models/project_releases.dart` and
   `functions/src/projects.js`: change them together, with
   `test/shared/release_cases.json`.
5. Add the tool to the list in `test/server.test.ts`, with tests, and call it
   through `call()`, which looks for secrets in every answer.
