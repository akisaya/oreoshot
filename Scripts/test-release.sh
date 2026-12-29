#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

# Exercise the release path without environment secrets or release artifacts.
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
stage=$(mktemp -d "$PWD/dist/.test-release.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Scripts" "$stage/dist/ci"
cp Scripts/prepare-release.sh "$stage/Scripts/"
cp dist/ci/OreoShot-macOS-arm64.zip "$stage/dist/ci/"
cd "$stage"
security list-keychains -d user > initial-keychains

export OREOSHOT_SIGNING_PASSWORD
OREOSHOT_SIGNING_PASSWORD=$(/usr/bin/openssl rand -hex 32)
/usr/bin/openssl req -newkey rsa:3072 -x509 -sha256 -days 1 -nodes -batch \
    -subj "/CN=OreoShot Signing Test/O=OreoShot" \
    -addext 'basicConstraints=critical,CA:FALSE' \
    -addext 'keyUsage=critical,digitalSignature' \
    -addext 'extendedKeyUsage=critical,codeSigning' \
    -keyout key.pem -out cert.pem
/usr/bin/openssl pkcs12 -export -descert -out identity.p12 -inkey key.pem \
    -in cert.pem -passout env:OREOSHOT_SIGNING_PASSWORD
OREOSHOT_SIGNING_P12=$(/usr/bin/base64 -i identity.p12) ./Scripts/prepare-release.sh "v$version"
security list-keychains -d user | cmp - initial-keychains

file="OreoShot-$version-macOS-arm64.zip"
(cd dist/release && shasum -a 256 -c "$file.sha256")
ditto -x -k "dist/release/$file" check
codesign -d --extract-certificates=leaf- check/OreoShot.app
/usr/bin/openssl x509 -in cert.pem -outform DER | cmp - leaf-0
