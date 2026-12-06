#!/bin/zsh
# Creates a self-signed code-signing identity in the login keychain. Signing every build with the same
# identity keeps macOS privacy permissions (Microphone, Screen & System Audio Recording) across rebuilds.
set -euo pipefail
NAME="Realtime HUD Local"
if security find-certificate -c "$NAME" >/dev/null 2>&1; then
    echo "Identity already exists: $NAME"
    exit 0
fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/cert.cnf" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
openssl pkcs12 -export -legacy -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout pass:realtimehud 2>/dev/null \
  || openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout pass:realtimehud
security import "$WORK/identity.p12" -k ~/Library/Keychains/login.keychain-db \
    -P realtimehud -T /usr/bin/codesign
echo "Created identity: $NAME"
