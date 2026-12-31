#!/bin/bash
# Packs the built app for the Microsoft Store, on Windows:
#   bash store/pack.sh 1.0.7.0 build/digital-munshi-store.msix
# The package is not signed: the Store does that, and nobody can install it before.
set -euo pipefail
version=$1 output=$2
export MSYS_NO_PATHCONV=1 # keeps /p as it is
kit=$(ls -d "/c/Program Files (x86)/Windows Kits/10/bin/"10.*/x64 | sort -V | tail -1)
folder=build/store
rm -rf "$folder"
cp -r build/windows/x64/runner/Release "$folder"
cp -r store/assets "$folder/"
sed "s/VERSION/$version/" store/AppxManifest.xml > "$folder/AppxManifest.xml"
# Lets Windows find the icons made for each size.
"$kit/makepri.exe" createconfig /cf build/priconfig.xml /dq en-US /o > /dev/null
"$kit/makepri.exe" new /pr "$folder" /cf build/priconfig.xml /mn "$folder/AppxManifest.xml" /of "$folder/resources.pri" /o > /dev/null
"$kit/makeappx.exe" pack /d "$folder" /p "$output" /o | tail -1
