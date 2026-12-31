#!/bin/bash
# Run from any directory. Pass image names without .png to refresh a subset.
set -euo pipefail
cd "$(dirname "$0")/../.."

for name in "$@"; do
    if [[ ! "$name" =~ ^[a-z0-9-]+$ ]] || ! grep -Fq "docs/images/$name.png" README.md; then
        echo "Unknown README image '$name'." >&2
        exit 1
    fi
done

xcodebuild -project pasket.xcodeproj -scheme pasket -configuration Debug \
    -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build

build="$PWD/.build/DerivedData/Build/Products/Debug"
app="$build/pasket.app/Contents"
work=$(mktemp -d "$PWD/.build/screenshots.XXXXXX")
trap 'rm -rf "$work"' EXIT

# Use the app's views and version, with a separate executable and preferences.
plist="$work/Info.plist"
plutil -create xml1 "$plist"
for key in CFBundleShortVersionString CFBundleVersion; do
    plutil -insert "$key" -string "$(plutil -extract "$key" raw "$app/Info.plist")" "$plist"
done
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macos26.0" \
    -I "$build" "$app/MacOS/pasket.debug.dylib" -Xlinker -rpath -Xlinker "$app/MacOS" \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$plist" \
    docs/screenshots/Render.swift -o "$work/Render"

# Stage the complete set before replacing any checked-in images.
"$work/Render" "$work" -AppleLanguages '(en)' -AppleLocale en_US
cp pasket/Assets.xcassets/AppIcon.appiconset/icon-256.png "$work/icon.png"
diff -u <(grep -Eo 'docs/images/[a-z0-9-]+\.png' README.md | sort -u) \
        <(cd "$work" && printf 'docs/images/%s\n' *.png | sort)

if [[ $# == 0 ]]; then
    cp "$work"/*.png docs/images/
else
    for name in "$@"; do
        cp "$work/$name.png" docs/images/
    done
fi
