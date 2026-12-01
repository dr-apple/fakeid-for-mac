#!/bin/zsh
# One-time setup on the release machine. Creates
#  1. a self-signed code signing certificate in its own keychain
#  2. an Ed25519 key that signs updates, stored in the login keychain
# No private key is ever written into the repository. BACK BOTH UP: without
# them, installed copies cannot be updated any more.
set -euo pipefail
cd "$(dirname "$0")/.."
KEYCHAIN=$HOME/Library/Keychains/fakeid-signing.keychain-db
[[ -f $KEYCHAIN ]] && { echo "already set up"; exit 1; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; chmod 700 "$TMP"

P=$(openssl rand -hex 24)
print -r -- "add-generic-password -U -a $USER -s fakeid-signing-keychain -w $P" | security -i
print -r -- "create-keychain -p $P \"$KEYCHAIN\"" | security -i
print -r -- "unlock-keychain -p $P \"$KEYCHAIN\"" | security -i
security set-keychain-settings -lut 900 "$KEYCHAIN"
cat > "$TMP/c.cnf" <<EOF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=FakeID Signing
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
EOF
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -days 7300 -config "$TMP/c.cnf" -keyout "$TMP/k.pem" -out "$TMP/c.pem" 2>/dev/null
export P
/usr/bin/openssl pkcs12 -export -inkey "$TMP/k.pem" -in "$TMP/c.pem" -name "FakeID Signing" -out "$TMP/i.p12" -passout env:P
print -r -- "import \"$TMP/i.p12\" -k \"$KEYCHAIN\" -P $P -T /usr/bin/codesign" | security -i
print -r -- "set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $P \"$KEYCHAIN\"" | security -i >/dev/null
# codesign only finds keychains on the search list
security list-keychains -d user -s $(security list-keychains -d user | tr -d '"') "$KEYCHAIN"

swift scripts/sign.swift keygen > Resources/update-key.pub
echo "done, public update key: $(<Resources/update-key.pub)"
