#!/bin/zsh
# Builds the app and packages it as dist/F75-Light-Studio-<version>.dmg.
set -e
cd "$(dirname "$0")"
VERSION="1.0"
./build.sh
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "F75 Light Studio.app" "$STAGE/F75 Light Studio.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "dist/F75-Light-Studio-$VERSION.dmg"
hdiutil create -quiet -volname "F75 Light Studio $VERSION" -srcfolder "$STAGE" -ov -format UDZO "dist/F75-Light-Studio-$VERSION.dmg"
echo "Built $PWD/dist/F75-Light-Studio-$VERSION.dmg"
