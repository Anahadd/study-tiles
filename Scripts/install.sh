#!/bin/zsh
set -euo pipefail
sourceApp="$1"
target="$HOME/Applications/Study Tiles.app"
codesign --verify --strict "$sourceApp"
if [[ "$(codesign -dv "$sourceApp" 2>&1)" == *"Signature=adhoc"* ]]; then
    echo "Run make identity once or specify SIGNING_IDENTITY before installing." >&2
    exit 1
fi
mkdir -p "$HOME/Applications"
if [[ -e "$target" ]]; then
    previous=$(codesign -d -r- "$target" 2>&1 | sed -n 's/^designated => //p') || true
    current=$(codesign -d -r- "$sourceApp" 2>&1 | sed -n 's/^designated => //p') || true
    if [[ -z "$previous" || -z "$current" ]] || ! codesign --verify --strict -R="$previous" "$sourceApp" || ! codesign --verify --strict -R="$current" "$target"; then
        echo "The installed copy has a different identity. Leaving it in place." >&2
        exit 1
    fi
    if pgrep -fx "$target/Contents/MacOS/StudyTiles( .*)?" >/dev/null; then
        echo "Quit Study Tiles from its menu bar icon, then run make install again." >&2
        exit 1
    fi
fi
stage=$(mktemp -d "$HOME/Applications/.study-tiles.XXXXXX")
trap 'if [[ -d "$stage/previous" && ! -e "$target" ]]; then mv "$stage/previous" "$target"; fi; rm -rf "$stage"' EXIT
ditto "$sourceApp" "$stage/new"
codesign --verify --strict "$stage/new"
if [[ -d "$target" ]]; then mv "$target" "$stage/previous"; fi
mv "$stage/new" "$target"
open "$target" --args --editor
