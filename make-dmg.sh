#!/bin/zsh
# Builds the app and packages it as dist/AULU-F75-Light-<version>.dmg.
set -e
cd "$(dirname "$0")"
VERSION="1.0"
./build.sh
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "AULU F75 Light.app" "$STAGE/AULU F75 Light.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "dist/AULU-F75-Light-$VERSION.dmg"
hdiutil create -quiet -volname "AULU F75 Light $VERSION" -srcfolder "$STAGE" -ov -format UDZO "dist/AULU-F75-Light-$VERSION.dmg"
echo "Built $PWD/dist/AULU-F75-Light-$VERSION.dmg"
