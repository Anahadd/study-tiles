#!/bin/zsh
# One-time bootstrap. Never recreate a missing identity as part of an update.
set -euo pipefail
umask 077
cd "${0:a:h}"
dest="$HOME/Library/Application Support/Study Tiles Community/Signing"
service=io.github.anahadd.StudyTiles.signing
if [[ -e "$dest" ]] || security find-generic-password -s "$service" -a "$USER" >/dev/null 2>&1; then
  echo 'Signing setup already exists. Use make build.' >&2
  echo "If its keychain or password is lost, start over with these steps:" >&2
  print -r -- "  1. Delete \"$dest\"" >&2
  print -r -- "  2. Run: security delete-generic-password -s $service -a \"$USER\"" >&2
  echo "  3. Run: make identity" >&2
  print -r -- "  4. Quit Study Tiles, move \"$HOME/Applications/Study Tiles.app\" to the Trash, then run: make install" >&2
  echo "  5. Allow window access for Study Tiles again, because the new signature counts as a new app." >&2
  exit 1
fi
base=$(mktemp -d)
cd "$base"
kc="$base/temporary.keychain-db"
trap 'security delete-keychain "$kc" >/dev/null 2>&1 || true; rm -rf "$base"' EXIT
secret=$(/usr/bin/openssl rand -hex 32)
# Do not expose passwords in process listings or persist plaintext keys.
secure() { print -r -- "$1" | /usr/bin/security -i >/dev/null 2>&1; }
secure "create-keychain -p $secret \"$kc\""
[[ -f "$kc" ]]
secure "unlock-keychain -p $secret \"$kc\""
cat > config <<'CONFIG'
[req]
prompt=no
distinguished_name=dn
x509_extensions=ext
[dn]
CN=Study Tiles Community Local Signing
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CONFIG
export PFXPASS=$(/usr/bin/openssl rand -hex 32)
/usr/bin/openssl req -new -x509 -newkey rsa:3072 -passout env:PFXPASS -keyout private.pem -out public.pem -days 7300 -config config 2>create.log
/usr/bin/openssl pkcs12 -export -inkey private.pem -passin env:PFXPASS -in public.pem -out identity.p12 -passout env:PFXPASS
secure "import identity.p12 -k \"$kc\" -T /usr/bin/codesign -P $PFXPASS -x"
unset PFXPASS
secure "set-key-partition-list -S apple-tool: -s -k $secret \"$kc\""
id=$(/usr/bin/openssl x509 -in public.pem -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)
security find-identity -p codesigning "$kc" | grep -F "$id"
security lock-keychain "$kc"
secure "add-generic-password -s $service -a \"$USER\" -l \"Study Tiles community signing keychain\" -w $secret"
[[ "$(security find-generic-password -w -s "$service" -a "$USER")" == "$secret" ]]
mkdir -p -m 700 "$dest"
install -m 600 "$kc" "$dest/local.keychain-db"
print -r -- "$id" > "$dest/identity"
