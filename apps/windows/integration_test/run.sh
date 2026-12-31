#!/bin/bash
# Runs the offline test on a Windows PC (Git Bash) against local Firebase
# servers with the project's real rules. Never touches the live project.
#   run.sh 1 2   the offline test: two starts of the app
#   run.sh 3     the stress test
#   run.sh chat  the chat test
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "${1:?which runs}" != "inside" ]; then
  servers=$(mktemp -d)
  cp integration_test/firebase.json ../../firestore.rules ../../storage.rules "$servers/"
  # Chat messages may only link to files on Google's own server; here files are
  # on the local one. Only this copy says so.
  sed -i 's|https://firebasestorage\[.\]googleapis\[.\]com/|http://127[.]0[.]0[.]1:9199/|' "$servers/firestore.rules"
  grep -q '127\[.\]0' "$servers/firestore.rules"
  # Kept running for both starts of the app.
  npx --yes firebase-tools@15 emulators:exec --only auth,firestore,storage \
    --project sprint14-d3ab2 --config "$(cygpath -m "$servers")/firebase.json" \
    "bash integration_test/run.sh inside $*"
  exit
fi

shift
for run in "$@"; do
  test=offline_test
  [ "$run" != chat ] || test=chat_test
  flutter test "integration_test/$test.dart" -d windows \
    --dart-define=FIREBASE_WEB_API_KEY=demo --dart-define=RUN=$run
done
