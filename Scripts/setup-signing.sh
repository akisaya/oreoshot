#!/bin/bash
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin

name="OreoShot Local Code Signing"
keychain=$(security login-keychain | sed -E 's/^[[:space:]]*"([^"]+)"$/\1/')
config="$HOME/Library/Application Support/OreoShot/signing-identity"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/oreoshot-signing.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT

# Never silently rotate a previously configured identity.
existing=$(security find-certificate -a -c "$name" -Z "$keychain")
if [[ ! -f "$config" && -z "$existing" ]]; then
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
if [[ ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] || [[ -f "$config" && "$identity" != "$(cat "$config")" ]]; then
    echo "登录钥匙串中的 $name 证书缺失、重名或与已保存的指纹不符。请检查钥匙串。" >&2
    exit 1
fi
if ! security find-identity -p codesigning "$keychain" | grep -Fq "$identity"; then
    echo "缺少 $name 对应的代码签名私钥。请检查登录钥匙串。" >&2
    exit 1
fi
if [[ ! -f "$config" ]]; then
    mkdir -p "$(dirname "$config")"
    printf '%s\n' "$identity" > "$config"
fi
echo "已配置 $name ($identity)"
