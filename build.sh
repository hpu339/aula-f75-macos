#!/bin/zsh
# Builds "F75 Light Studio.app" next to this script.
#   ./build.sh                   universal app, ad-hoc signed
#   SIGN_ID="My Cert" ./build.sh sign with a local certificate, so macOS keeps
#                                privacy permissions across rebuilds
set -e
cd "$(dirname "$0")"
NAME="F75 Light Studio"
NAME_ZH="F75 灯效工作台"
BUNDLE_ID="local.f75music"
APP="$NAME.app"
VERSION="1.0"
SOURCES=(Core.swift Effects.swift AIStatus.swift Localization.swift AIEffects.swift CodexMonitor.swift App.swift)
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
for arch in arm64 x86_64; do
    swiftc -O -parse-as-library -target "$arch-apple-macos13.0" "${SOURCES[@]}" -o "$TMP/F75Music-$arch"
done
lipo -create "$TMP/F75Music-arm64" "$TMP/F75Music-x86_64" -output "$APP/Contents/MacOS/F75Music"

mkdir -p "$APP/Contents/Helpers"
for arch in arm64 x86_64; do
    swiftc -O -parse-as-library -target "$arch-apple-macos13.0" CodexApprovalHook.swift -o "$TMP/CodexApprovalHook-$arch"
done
lipo -create "$TMP/CodexApprovalHook-arm64" "$TMP/CodexApprovalHook-x86_64" -output "$APP/Contents/Helpers/F75CodexApprovalHook"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>F75Music</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

mkdir -p "$APP/Contents/Resources/zh-Hans.lproj"
cp zh-Hans.lproj/Localizable.strings "$APP/Contents/Resources/zh-Hans.lproj/Localizable.strings"
cat > "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<STRINGS
"CFBundleName" = "$NAME_ZH";
"CFBundleDisplayName" = "$NAME_ZH";
STRINGS

codesign --force --sign "${SIGN_ID:--}" --identifier local.f75music.codex-approval "$APP/Contents/Helpers/F75CodexApprovalHook"
codesign --force --sign "${SIGN_ID:--}" --identifier "$BUNDLE_ID" "$APP"
echo "Built $PWD/$APP"
