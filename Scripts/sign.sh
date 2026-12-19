#!/bin/zsh
set -euo pipefail
cd "${0:a:h}"
dest="$HOME/Library/Application Support/Study Tiles Community/Signing"
kc="$dest/local.keychain-db"
if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
    exec codesign --force --sign "$SIGNING_IDENTITY" "$1"
fi
if [[ ! -d "$dest" ]]; then
    if security find-generic-password -s io.github.anahadd.StudyTiles.signing -a "$USER" >/dev/null 2>&1; then
        echo "Restore your local signing keychain before rebuilding." >&2
        exit 1
    fi
    echo "Ad-hoc development build. Run make identity for a persistent local signature."
    exec codesign --force --sign - "$1"
fi
id=$(<"$dest/identity")
[[ -f "$kc" && ${#id} -eq 40 ]] || { echo 'Missing Study Tiles signing identity. Restore the original signing keychain.' >&2; exit 1; }
secret=$(security find-generic-password -w -s io.github.anahadd.StudyTiles.signing -a "$USER")
trap 'security lock-keychain "$kc" 2>/dev/null || true' EXIT
print -r -- "unlock-keychain -p $secret \"$kc\"" | /usr/bin/security -i >/dev/null 2>&1
unset secret
codesign --force --sign "$id" --keychain "$kc" --timestamp=none "$1"
codesign --verify --strict -R="identifier \"io.github.anahadd.StudyTiles\" and certificate leaf = H\"$id\"" "$1"
codesign -d -r- "$1"
