#!/bin/bash
# Create a self-signed code signing certificate for LOCAL development builds.
#
# Run this once per machine. Pair it with scripts/sign-local.sh:
#
#   scripts/make-local-cert.sh
#   npx electron-builder --mac --arm64 --dir --publish never
#   scripts/sign-local.sh "dist/mac-arm64/Airplane Banner.app"
#   ditto "dist/mac-arm64/Airplane Banner.app" "/Applications/Airplane Banner.app"
#
# This only makes the app runnable on THIS machine. A self-signed certificate is
# not trusted by anyone else's Mac, so it does nothing for people who download a
# release. Public distribution needs a Developer ID Application certificate from
# the Apple Developer Program plus notarization.

set -euo pipefail

NAME="${1:-Airplane Banner Local Signing}"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

if security find-identity -p codesigning | grep -qF "$NAME"; then
  echo "identity already exists: $NAME"
  exit 0
fi

cat > "$WORKDIR/cert.cnf" <<EOF
[req]
distinguished_name=dn
x509_extensions=v3
prompt=no
[dn]
CN=$NAME
[v3]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
EOF

echo "==> generating key and certificate"
openssl req -x509 -newkey rsa:2048 -days 3650 -nodes \
  -keyout "$WORKDIR/key.pem" -out "$WORKDIR/cert.pem" \
  -config "$WORKDIR/cert.cnf" 2>/dev/null

# Apple's keychain importer cannot read OpenSSL 3's default PKCS#12 encryption,
# so force the legacy algorithms it understands.
echo "==> packaging as PKCS#12"
openssl pkcs12 -export \
  -inkey "$WORKDIR/key.pem" -in "$WORKDIR/cert.pem" \
  -out "$WORKDIR/ident.p12" -passout pass:temp -name "$NAME" \
  -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1 2>/dev/null

echo "==> importing into login keychain"
security import "$WORKDIR/ident.p12" \
  -k "$HOME/Library/Keychains/login.keychain-db" \
  -P temp -T /usr/bin/codesign

echo
echo "Done. Identity created: $NAME"
echo
echo "The certificate is untrusted, which is fine — codesign can still use it and"
echo "that is enough to stop macOS from deleting the app on launch. To silence"
echo "verification warnings you can optionally mark it trusted (needs admin):"
echo
echo "  security add-trusted-cert -d -r trustRoot -p codeSign \\"
echo "    -k /Library/Keychains/System.keychain <path-to-cert.pem>"
