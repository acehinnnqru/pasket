#!/bin/bash
# A normal Xcode build and the TestFlight archive must be updater-free.
set -euo pipefail
contents="$1/Contents"
dependencies="$(otool -L "$contents/MacOS/pasket")"
info="$(plutil -p "$contents/Info.plist")"
[[ ! -e "$contents/Frameworks/Sparkle.framework" && "$dependencies" != *Sparkle.framework* ]]
[[ "$info" != *SUFeedURL* && "$info" != *SUPublicEDKey* && "$info" != *PasketRelease* ]]
[[ "$info" != *SUEnableInstallerLauncherService* && "$info" != *SUEnableDownloaderService* ]]
