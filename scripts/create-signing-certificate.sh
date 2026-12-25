#!/bin/zsh
# Creates the certificate that build-app.sh signs with, in your login Keychain. Needed once for each Mac.
# It only shows that each build is the same app. Your Mac does not trust it for anything else.
set -euo pipefail
umask 077

name="Skydive Signing"
# A second one would make macOS ask for the app's permissions again.
if security find-identity -p codesigning | grep -qE '"(Skydive|VoicePilot) Signing"'; then
  echo "The signing certificate is already in your Keychain."
  exit
fi

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
cat > "$work/settings" <<END
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = $name
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
END
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/settings" -keyout "$work/key" -out "$work/certificate" 2>/dev/null
/usr/bin/openssl rsa -in "$work/key" -out "$work/rsa" 2>/dev/null
keychain="$HOME/Library/Keychains/login.keychain-db"
# -x: the key can't be copied out of the Keychain. -T: only codesign may ask to use it.
security import "$work/rsa" -k "$keychain" -t priv -f openssl -x -T /usr/bin/codesign
security import "$work/certificate" -k "$keychain" -t cert
echo "Created \"$name\". The next build asks for your Mac password. Choose Always Allow."
