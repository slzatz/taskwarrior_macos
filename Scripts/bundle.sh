#!/bin/sh
# Wraps a built executable in build/Taskwarrior.app, the bundle the Dock icon points to.
#   Scripts/bundle.sh <path to the TaskwarriorApp executable>
# Used by the Makefile and by the Xcode scheme's build post-action, so that both
# produce the same app.
set -eu

binary=$1
cd "$(dirname "$0")/.."

bundle=build/Taskwarrior.app
mkdir -p build
# Assembled aside and moved into place, so a failure leaves the last good app alone.
staging=$(mktemp -d build/.bundle.XXXXXX)
trap 'rm -rf "$staging"' EXIT
contents=$staging/Taskwarrior.app/Contents

mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$binary" "$contents/MacOS/Taskwarrior"
cp Resources/Info.plist "$contents/Info.plist"
cp Resources/AppIcon.icns "$contents/Resources/AppIcon.icns"
printf 'APPL????' > "$contents/PkgInfo"
codesign --force --sign - "$staging/Taskwarrior.app"

rm -rf "$bundle"
mv "$staging/Taskwarrior.app" "$bundle"
echo "Built $bundle"
