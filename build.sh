#!/bin/bash
# Builds MemoScribe.app. Needs: Xcode command line tools. Run ./get_deps.sh once first, then ./build.sh.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
DEPS="${MEMOSCRIBE_DEPS:-$HOME/Library/Caches/memoscribe-build}"   # whisper.cpp build, sherpa-onnx and Sparkle live here
OUT="$DEPS/memoscribe-build"   # keep the build off iCloud-synced folders: their file tags can break signing
APP="$OUT/MemoScribe.app"
SPARKLE="$DEPS/sparkle"
SHERPA="$DEPS/sherpa-onnx-v2.0.3-osx-arm64-shared-no-tts"
for need in "$DEPS/whisper.cpp/build/bin/whisper-cli" "$SHERPA/bin/sherpa-onnx-offline-speaker-diarization" "$SPARKLE/Sparkle.framework"; do
  [ -e "$need" ] || { echo "Missing dependency: $need"; echo "Run ./get_deps.sh first."; exit 1; }
done
mkdir -p "$OUT"
[ -d "$APP" ] && mv "$APP" "$HOME/.Trash/MemoScribe-build-$(date +%s).app"
mkdir -p "$APP/Contents/Frameworks" "$APP/Contents/MacOS" "$APP/Contents/Resources/bin" "$APP/Contents/Resources/lib"
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 -parse-as-library \
  -o "$APP/Contents/MacOS/MemoScribe" "$HERE"/src/*.swift -F "$SPARKLE" -Xlinker -rpath -Xlinker @executable_path/../Frameworks -framework Sparkle -framework SwiftUI -framework AVFoundation -lsqlite3
# The AI connection (MCP server) ships inside the app so updates carry it.
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 -o "$APP/Contents/Resources/memoscribe-mcp" "$HERE/src/Store.swift" "$HERE/src/SearchKit.swift" "$HERE/mcp/main.swift"
cp "$DEPS/whisper.cpp/build/bin/whisper-cli" "$APP/Contents/Resources/bin/"
cp "$SHERPA/bin/sherpa-onnx-offline-speaker-diarization" "$APP/Contents/Resources/bin/"
cp "$SHERPA/lib/libonnxruntime.dylib" "$APP/Contents/Resources/lib/"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
[ -f "$HERE/icon/AppIcon.icns" ] && cp "$HERE/icon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# macOS 26+ icon: compiled asset catalog (full-bleed art) so the system doesn't put the icon in its gray frame.
if [ -d "$HERE/icon/Assets.xcassets" ] && [ -x /Applications/Xcode.app/Contents/Developer/usr/bin/actool ]; then
  AC="$OUT/actool-out"; [ -d "$AC" ] && mv "$AC" "$HOME/.Trash/actool-out-$(date +%s)"; mkdir -p "$AC"
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /Applications/Xcode.app/Contents/Developer/usr/bin/actool "$HERE/icon/Assets.xcassets" --compile "$AC" --app-icon AppIcon --output-partial-info-plist "$AC/partial.plist" --platform macosx --minimum-deployment-target 13.0 --target-device mac >/dev/null
  cp "$AC/Assets.car" "$APP/Contents/Resources/Assets.car"
fi
ditto "$SPARKLE/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
xattr -cr "$APP"
# Signing: if a code-signing identity named "MemoScribe Signing" is in your keychain, use it, so macOS
# sees every rebuild as the same app and keeps Full Disk Access and other permissions.
# Otherwise fall back to ad-hoc signing (fine for local builds; permissions reset after each rebuild).
# Override with MEMOSCRIBE_SIGN_ID="Your Identity".
SIGN_ID="${MEMOSCRIBE_SIGN_ID:-MemoScribe Signing}"
if security find-identity -v -p codesigning 2>/dev/null | grep -qF "$SIGN_ID"; then
  echo "Signing with '$SIGN_ID'"; SIGN=(--force --options runtime --timestamp=none -s "$SIGN_ID")
else
  echo "NOTE: '$SIGN_ID' certificate not found, signing ad-hoc."; SIGN=(--force --sign -)
fi
# Nested code first, then the framework, then the app itself.
SF="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
for x in "$SF/XPCServices/"*.xpc "$SF/Updater.app" "$SF/Autoupdate"; do codesign "${SIGN[@]}" "$x"; done
codesign "${SIGN[@]}" "$APP/Contents/Frameworks/Sparkle.framework"
codesign "${SIGN[@]}" "$APP/Contents/Resources/memoscribe-mcp"
codesign "${SIGN[@]}" "$APP/Contents/Resources/lib/libonnxruntime.dylib"
codesign "${SIGN[@]}" "$APP/Contents/Resources/bin/whisper-cli"
# The sherpa helper is its own process, so it needs disable-library-validation too;
# without it macOS refuses to load the self-signed libonnxruntime.dylib (no Team ID) and speaker labels crash.
codesign "${SIGN[@]}" --entitlements "$HERE/signing_entitlements.plist" "$APP/Contents/Resources/bin/sherpa-onnx-offline-speaker-diarization"
codesign "${SIGN[@]}" --entitlements "$HERE/signing_entitlements.plist" "$APP"
codesign --verify --deep --strict "$APP" && echo "BUILT $APP"
codesign -dv "$APP" 2>&1 | grep -E "^(Authority|Signature)" | head -1
