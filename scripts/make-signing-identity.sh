#!/bin/sh
# Create the stable local code-signing identity used by build-app.sh.
#
# macOS grants Accessibility/Microphone/Screen Recording to a binary's code
# requirement. With ad-hoc signing that requirement is the build's cdhash, so
# every rebuild asks for consent again. A certificate-bound requirement
# (identifier + certificate leaf) survives rebuilds.
set -eu

keychain=${BUBBLECHAT_SIGN_KEYCHAIN:-$HOME/.config/bubble-chat/signing/bubblechat-signing.keychain-db}
identity=${BUBBLECHAT_SIGN_IDENTITY:-BubbleChat Local Signing}
password_file=${BUBBLECHAT_SIGN_PASSWORD_FILE:-$HOME/.config/bubble-chat/signing/keychain-password}

if [ -f "$keychain" ]; then
  if [ -f "$password_file" ]; then
    security unlock-keychain -p "$(cat "$password_file")" "$keychain" >/dev/null
  fi
  if security find-identity -p codesigning "$keychain" | grep -qF "\"$identity\""; then
    printf '%s\n' "签名身份已存在：$identity"
    exit 0
  fi
fi

dir=$(dirname "$keychain")
mkdir -p "$dir"
chmod 700 "$dir"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat > "$work/cs.cnf" <<EOF
[ req ]
default_bits = 2048
prompt = no
default_md = sha256
distinguished_name = dn
x509_extensions = v3
[ dn ]
CN = $identity
[ v3 ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$work/key.pem" -out "$work/cert.pem" \
  -days 3650 -config "$work/cs.cnf" -sha256 >/dev/null 2>&1
# -legacy keeps the PKCS#12 inside algorithms that macOS security(1) can read.
openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -out "$work/id.p12" \
  -name "$identity" -passout pass:bubble -legacy

password=$(openssl rand -hex 12)
rm -f "$keychain"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/id.p12" -k "$keychain" -P bubble \
  -T /usr/bin/codesign -T /usr/bin/security >/dev/null
# codesign must be able to use the key without an interactive keychain prompt.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
printf '%s' "$password" > "$password_file"
chmod 600 "$password_file"

printf '%s\n' "已创建签名身份：$identity"
