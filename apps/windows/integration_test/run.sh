#!/bin/bash
# Runs the offline test on a Windows PC (Git Bash) against local Firebase
# servers with the project's real rules. Never touches the live project.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "${1:-}" != "inside" ]; then
  servers=$(mktemp -d)
  cp integration_test/firebase.json ../../firestore.rules "$servers/"
  # Kept running for both starts of the app.
  npx --yes firebase-tools@15 emulators:exec --only auth,firestore \
    --project sprint14-d3ab2 --config "$(cygpath -m "$servers")/firebase.json" \
    "bash integration_test/run.sh inside"
  exit
fi

for run in 1 2; do
  flutter test integration_test/offline_test.dart -d windows \
    --dart-define=FIREBASE_WEB_API_KEY=demo --dart-define=RUN=$run
done
