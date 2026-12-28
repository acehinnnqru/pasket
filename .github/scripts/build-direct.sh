#!/bin/bash
# Build the GitHub variant without introducing a dependency in App Store archives.
# The caller supplies the signing options (or CODE_SIGNING_ALLOWED=NO for CI).
set -euo pipefail
umask 022
work_directory="$1"
tag="$2"
shift 2
mkdir -p "$work_directory"
work_directory="$(cd "$work_directory" && pwd)"
sparkle="$(cd "${SPARKLE_DIR:?}" && pwd)"
python3 -B .github/scripts/updates.py "$work_directory" "$tag" "${SPARKLE_PUBLIC_KEY:?}"

xcodebuild -project pasket.xcodeproj -scheme pasket -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$work_directory/DerivedData" \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) PASKET_DIRECT' \
  FRAMEWORK_SEARCH_PATHS="\"$sparkle\"" OTHER_LDFLAGS='$(inherited) -framework Sparkle' \
  INFOPLIST_FILE="$work_directory/Direct.plist" \
  CODE_SIGN_ENTITLEMENTS="$work_directory/Direct.entitlements" "$@" build

contents="$work_directory/DerivedData/Build/Products/Release/pasket.app/Contents"
ditto "$sparkle/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$contents/Resources/Sparkle-LICENSE.txt"
[[ "$(plutil -extract SUPublicEDKey raw -o - "$contents/Info.plist")" == "$SPARKLE_PUBLIC_KEY" ]]
[[ "$(plutil -extract PasketRelease raw -o - "$contents/Info.plist")" == "${tag#v}" ]]
otool -L "$contents/MacOS/pasket" | grep -F '@rpath/Sparkle.framework/' >/dev/null
