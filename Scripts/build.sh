#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

config="$HOME/Library/Application Support/OreoShot/signing-identity"
requirement='identifier "studio.oreoshot.mac"'
destination="$PWD/dist"
archive="OreoShot-macOS-$(uname -m).zip"
build=(swift build -c release)
if [[ $# == 1 && "$1" == "--ci" ]]; then
    # Isolate test builds from the installed app and its persistent identity.
    destination="$destination/ci"
    archive="OreoShot-macOS-universal.zip"
    build+=(--arch arm64 --arch x86_64)
    identity=-
elif [[ $# != 0 ]]; then
    echo "用法: $0 [--ci]" >&2
    exit 2
elif [[ -f "$config" ]]; then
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

"${build[@]}"
bin="$("${build[@]}" --show-bin-path)"
mkdir -p "$destination"
stage=$(mktemp -d "$destination/.oreoshot.XXXXXXXX")
output="$destination/OreoShot.app"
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
if [[ "$identity" == "-" ]]; then
    for arch in arm64 x86_64; do
        lipo "$app/Contents/MacOS/OreoShot" -verify_arch "$arch"
    done
fi
cp Resources/Fuji.png "$app/Contents/Resources/"
swift Scripts/Icon.swift "$stage"
iconutil -c icns "$stage/OreoShot.iconset" -o "$app/Contents/Resources/OreoShot.icns"
/usr/bin/codesign --force --sign "$identity" --identifier studio.oreoshot.mac "$app"
/usr/bin/codesign --verify --strict --all-architectures -R="$requirement" "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$archive"
ditto -x -k "$stage/$archive" "$stage/check"
/usr/bin/codesign --verify --strict --all-architectures -R="$requirement" "$stage/check/OreoShot.app"

# Publish only a verified bundle. Never rewrite the running executable in place.
if [[ -e "$output" ]]; then mv "$output" "$stage/previous.app"; fi
mv "$app" "$output"
mv -f "$stage/$archive" "$destination/$archive"
echo "$output"
