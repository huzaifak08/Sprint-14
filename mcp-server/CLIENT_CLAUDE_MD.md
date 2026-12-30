# For each client app's CLAUDE.md

Paste this into the client app's `CLAUDE.md`:

```markdown
## Digital Munshi (release tracking)

This app is tracked as a project in Digital Munshi, through the "Digital Munshi"
connector. Its project has at most 3 closed testing releases.

- Find the project with `get_project`, using this app's package name (the
  `applicationId` in `android/app/build.gradle` or `build.gradle.kts`). If none or
  several match, ask me. Never pick one yourself.
- When I say the first release was submitted and give the testing day, record both
  in one call: `record_release` with number 1 and `testingDay`.
- Before uploading to closed testing, check the project: how many of the 3 releases
  are used, and which testing day the next one is planned for. If the upload would
  be earlier than planned, or all 3 are used, ask me first.
- After an upload to closed testing SUCCEEDS, record that release with its version
  name and version code. Never before, and not if the upload failed.
- If a planned release has `askOwnerForDay`, ask me which testing day to use.
- Always tell me what you changed in Digital Munshi. If the connector can't be
  reached, say that nothing was recorded.
```

## Messages to try

1. "Which Digital Munshi project is this app, and what's next for it?"
2. "First release submitted, today is day 3 of testing."
3. "Upload the 2nd release to closed testing and record it."
4. "I've applied for production access today. Update the project."
5. "What did you change in Digital Munshi this week?"
