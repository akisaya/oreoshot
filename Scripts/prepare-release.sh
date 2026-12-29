#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

tag=${1:-}
archive=dist/ci/OreoShot-macOS-arm64.zip
stage=$(mktemp -d "$PWD/dist/.release.XXXXXXXX")
keychain="$stage/release.keychain-db"
cleanup() {
    if [[ -e "$keychain" ]]; then security delete-keychain "$keychain" || true; fi
    rm -rf "$stage"
}
trap cleanup EXIT

ditto -x -k "$archive" "$stage/input"
app="$stage/input/OreoShot.app"
requirement='identifier "studio.oreoshot.mac"'
codesign --verify --strict --all-architectures -R="$requirement" "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ || "$tag" != "v$version" ]]; then
    echo "标签须与应用版本一致，当前应为 v$version" >&2
    exit 1
fi

# A dedicated release identity is optional. Never replace an invalid one
# with an ad hoc signature or use the developer's login keychain.
if [[ -n "${OREOSHOT_SIGNING_P12:-}" || -n "${OREOSHOT_SIGNING_PASSWORD:-}" ]]; then
    if [[ -z "${OREOSHOT_SIGNING_P12:-}" || -z "${OREOSHOT_SIGNING_PASSWORD:-}" ]]; then
        echo "请同时配置发布证书和证书密码。" >&2
        exit 1
    fi
    printf '%s' "$OREOSHOT_SIGNING_P12" | /usr/bin/base64 -D > "$stage/identity.p12"
    unset OREOSHOT_SIGNING_P12
    # codesign still consults the user search list to build the certificate
    # chain with --keychain. delete-keychain removes our entry on exit.
    security list-keychains -d user > "$stage/keychains"
    search=("$keychain")
    while IFS= read -r path; do
        search+=("$path")
    done < <(sed -E 's/^[[:space:]]*"(.*)"$/\1/' "$stage/keychains")
    password=$(openssl rand -hex 32)
    security create-keychain -p "$password" "$keychain"
    security list-keychains -d user -s "${search[@]}"
    security unlock-keychain -p "$password" "$keychain"
    security import "$stage/identity.p12" -k "$keychain" -P "$OREOSHOT_SIGNING_PASSWORD" -x -T /usr/bin/codesign
    unset OREOSHOT_SIGNING_PASSWORD
    rm -f "$stage/identity.p12"
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
    identity=$(security find-identity -p codesigning "$keychain" | awk '/^[[:space:]]*[0-9]+\)/ {print $2}' | sort -u)
    if [[ ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
        echo "发布证书必须包含且仅包含一个代码签名身份和对应的私钥。" >&2
        exit 1
    fi
    if ! security find-identity -p codesigning | grep -F "$identity" >/dev/null; then
        echo "钥匙串搜索列表中找不到已导入的签名身份。" >&2
        exit 1
    fi
    codesign --force --keychain "$keychain" --sign "$identity" --identifier studio.oreoshot.mac "$app"
    requirement+=" and certificate leaf = H\"$identity\""
    ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/signed.zip"
    archive="$stage/signed.zip"
else
    echo "未配置固定发布证书，保留临时签名。升级后可能需要重新授权录屏。"
fi

ditto -x -k "$archive" "$stage/check"
codesign --verify --strict --all-architectures -R="$requirement" "$stage/check/OreoShot.app"
if [[ "$(lipo -archs "$stage/check/OreoShot.app/Contents/MacOS/OreoShot")" != arm64 ]]; then
    echo "OreoShot 发布包必须仅包含 arm64 架构。" >&2
    exit 1
fi
file="OreoShot-$version-macOS-arm64.zip"
mkdir -p dist/release
cp "$archive" "dist/release/$file"
(cd dist/release && shasum -a 256 "$file" > "$file.sha256")
echo "dist/release/$file"
