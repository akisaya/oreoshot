#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

config="$HOME/Library/Application Support/OreoShot/signing-identity"
requirement='identifier "studio.oreoshot.mac"'
if [[ -f "$config" ]]; then
    identity=$(cat "$config")
    if [[ ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] ||
       ! /usr/bin/security find-identity -p codesigning | grep -Fq "$identity"; then
        echo "找不到 OreoShot 已配置的签名身份。请检查登录钥匙串，构建已停止。" >&2
        exit 1
    fi
    requirement+=" and certificate leaf = H\"$identity\""
elif [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" != "-" ]]; then
    identity="$SIGN_IDENTITY"
else
    echo "请先运行 ./Scripts/setup-signing.sh 配置本机代码签名证书。" >&2
    exit 1
fi

swift build -c release
bin="$(swift build -c release --show-bin-path)"
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.oreoshot.XXXXXXXX")
output="$PWD/dist/OreoShot.app"
app="$stage/OreoShot.app"
cleanup() {
    if [[ -d "$stage/previous.app" && ! -e "$output" ]]; then
        mv "$stage/previous.app" "$output"
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents"
cp "$bin/OreoShot" "$app/Contents/MacOS/OreoShot"
cp Resources/Fuji.png "$app/Contents/Resources/"
swift Scripts/Icon.swift "$stage"
iconutil -c icns "$stage/OreoShot.iconset" -o "$app/Contents/Resources/OreoShot.icns"
/usr/bin/codesign --force --sign "$identity" --identifier studio.oreoshot.mac "$app"
/usr/bin/codesign --verify --strict -R="$requirement" "$app"
archive="OreoShot-macOS-$(uname -m).zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$archive"

# Publish only a verified bundle. Never rewrite the running executable in place.
if [[ -e "$output" ]]; then mv "$output" "$stage/previous.app"; fi
mv "$app" "$output"
mv -f "$stage/$archive" "dist/$archive"
echo "$output"
