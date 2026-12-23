#!/bin/bash
# Makes a zip to share: MemoScribe.app + Read Me First.txt
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
B="${MEMOSCRIBE_DEPS:-$HOME/Library/Caches/memoscribe-build}/memoscribe-build"
STAGE="$B/MemoScribe"
[ -d "$STAGE" ] && mv "$STAGE" "$HOME/.Trash/MemoScribe-stage-$(date +%s)"
mkdir -p "$STAGE"
ditto "$B/MemoScribe.app" "$STAGE/MemoScribe.app"
cp "$HERE/Read Me First.txt" "$STAGE/"
ZIP="$B/MemoScribe.zip"
[ -f "$ZIP" ] && mv "$ZIP" "$HOME/.Trash/MemoScribe-$(date +%s).zip"
cd "$B" && ditto -c -k --sequesterRsrc --keepParent "MemoScribe" "$ZIP"
ls -la "$ZIP"
