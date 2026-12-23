#!/bin/bash
# Makes the drag-to-install disk image: MemoScribe.app on the left, Applications shortcut on the right.
# Usage: ./make_dmg.sh [path/to/MemoScribe.app] [output.dmg]
# Defaults: the last build -> ./MemoScribe.dmg in this folder.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
DEPS="${MEMOSCRIBE_DEPS:-$HOME/Library/Caches/memoscribe-build}"
APP="${1:-$DEPS/memoscribe-build/MemoScribe.app}"
OUT="${2:-$HERE/MemoScribe.dmg}"
W="$DEPS/dmg-work"
[ -d "$W" ] && mv "$W" "$HOME/.Trash/dmg-work-$(date +%s)"
mkdir -p "$W/stage/.background"
ditto "$APP" "$W/stage/MemoScribe.app"
if [ -f "$HERE/Read Me First.txt" ]; then cp "$HERE/Read Me First.txt" "$W/stage/"; chflags hidden "$W/stage/Read Me First.txt"; fi
cp "$HERE/dmg/background.tiff" "$W/stage/.background/background.tiff"
ln -s /Applications "$W/stage/Applications"
hdiutil create -srcfolder "$W/stage" -volname MemoScribe -fs HFS+ -format UDRW -ov "$W/rw.dmg" >/dev/null
DEV=$(hdiutil attach -readwrite -noverify -noautoopen "$W/rw.dmg" | head -1 | awk '{print $1}')
MNT=$(mount | awk -v d="$DEV" 'index($1, d) == 1 {sub(/^.* on /, ""); sub(/ \(.*$/, ""); print}' | head -1)
[ -z "$MNT" ] && { echo "Could not find mounted image"; exit 1; }
VOLNAME=$(basename "$MNT")
chflags hidden "$MNT/Read Me First.txt" 2>/dev/null || true
osascript - "$VOLNAME" <<'AS' >/dev/null
on run argv
  set volName to item 1 of argv
  tell application "Finder"
    tell disk volName
      open
      set w to container window
      set current view of w to icon view
      set toolbar visible of w to false
      set statusbar visible of w to false
      set bounds of w to {200, 120, 840, 520}
      set opts to icon view options of w
      set arrangement of opts to not arranged
      set icon size of opts to 112
      set text size of opts to 13
      set background picture of opts to file ".background:background.tiff"
      set position of item "MemoScribe.app" of w to {160, 180}
      set position of item "Applications" of w to {480, 180}
      close
      open
      update without registering applications
      delay 2
      close
    end tell
  end tell
end run
AS
# Custom volume icon (hdiutil create drops .VolumeIcon.icns, so copy it onto the mounted image).
cp "$APP/Contents/Resources/AppIcon.icns" "$MNT/.VolumeIcon.icns"
SetFile -a C "$MNT"
sync
hdiutil detach "$DEV" >/dev/null || hdiutil detach "$DEV" -force >/dev/null
[ -f "$W/MemoScribe.dmg" ] && mv "$W/MemoScribe.dmg" "$HOME/.Trash/dmg-tmp-$(date +%s).dmg"
hdiutil convert "$W/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$W/MemoScribe.dmg" >/dev/null
# Sign the disk image only if the signing identity is available; otherwise leave it unsigned.
SIGN_ID="${MEMOSCRIBE_SIGN_ID:-MemoScribe Signing}"
if security find-identity -v -p codesigning 2>/dev/null | grep -qF "$SIGN_ID"; then
  codesign --force --timestamp=none -s "$SIGN_ID" "$W/MemoScribe.dmg"
  codesign --verify "$W/MemoScribe.dmg"
fi
[ -f "$OUT" ] && mv "$OUT" "$HOME/.Trash/$(basename "$OUT" .dmg)-$(date +%s).dmg"
cp "$W/MemoScribe.dmg" "$OUT"
echo "DMG: $OUT"; ls -la "$OUT"
