#!/bin/zsh
# Builds build/VoicePilot.app.
# Run create-signing-certificate.sh once first, so macOS keeps the app's permissions after a rebuild.
# SIGN_AS picks another signing identity.
set -euo pipefail
cd "${0:h}/.."

swift build -c release --product VoicePilot
new=build/new/VoicePilot.app
app=build/VoicePilot.app
rm -rf build/new
mkdir -p "$new/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/VoicePilot" "$new/Contents/MacOS/"
cp scripts/Info.plist "$new/Contents/Info.plist"

signer=${SIGN_AS:-$(security find-identity -p codesigning | awk '/"VoicePilot Signing"/ && !id { id = $2 } END { print id }')}
if [[ -z $signer ]]; then
  echo "No signing certificate, so macOS will ask for the app's permissions again."
  signer=-
fi
# The hardened runtime stops other programs from loading code into this one and borrowing its permissions.
codesign --force --options runtime --entitlements scripts/VoicePilot.entitlements --sign "$signer" "$new"
# Only now, so a build that fails leaves the last one in place.
rm -rf "$app"
mv "$new" "$app"
rmdir build/new
echo "Built $app"
