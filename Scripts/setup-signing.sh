#!/bin/bash
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin

name="OreoShot Local Code Signing"
keychain=$(security login-keychain | sed -E 's/^[[:space:]]*"([^"]+)"$/\1/')
config="$HOME/Library/Application Support/OreoShot/signing-identity"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/oreoshot-signing.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT

# Only an explicit selection may replace a saved identity.
if [[ $# == 2 && "$1" == --identity ]]; then
    identity=$(printf '%s' "$2" | tr 'a-f' 'A-F')
elif [[ $# != 0 ]]; then
    echo "用法: $0 [--identity <40 位 SHA-1 指纹>]" >&2
    exit 2
elif [[ -f "$config" ]]; then
    identity=$(cat "$config")
else
    existing=$(security find-certificate -a -c "$name" -Z "$keychain")
    if [[ -z "$existing" ]]; then
        openssl req -newkey rsa:3072 -x509 -sha256 -days 3650 -nodes -batch \
            -subj "/CN=$name/O=OreoShot" \
            -addext 'basicConstraints=critical,CA:FALSE' \
            -addext 'keyUsage=critical,digitalSignature' \
            -addext 'extendedKeyUsage=critical,codeSigning' \
            -keyout "$tmp/identity.pem" -out "$tmp/cert.pem"
        cat "$tmp/cert.pem" >> "$tmp/identity.pem"
        security import "$tmp/identity.pem" -k "$keychain" -f pemseq -x -T /usr/bin/codesign
        rm -f "$tmp/identity.pem"
    fi
    identity=$(security find-certificate -a -c "$name" -Z "$keychain" | awk '/^SHA-1 hash:/ {print $3}')
fi

if [[ ! "$identity" =~ ^[0-9A-F]{40}$ ]]; then
    echo "请指定唯一的 40 位代码签名证书指纹。" >&2
    exit 1
fi
if ! security find-identity -p codesigning "$keychain" | awk -v id="$identity" '$2 == id {found=1} END {exit !found}'; then
    echo "登录钥匙串缺少对应的代码签名证书或私钥，未更改签名配置。" >&2
    exit 1
fi
if [[ ! -f "$config" || "$identity" != "$(cat "$config")" ]]; then
    mkdir -p "$(dirname "$config")"
    if [[ -f "$config" ]]; then
        cp "$config" "$config.previous"
    fi
    printf '%s\n' "$identity" > "$tmp/identity"
    mv -f "$tmp/identity" "$config"
fi
echo "已配置 OreoShot 代码签名身份 ($identity)"
