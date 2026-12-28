#!/usr/bin/env python3
"""Generate the Sparkle configuration only for direct builds."""

import base64
from pathlib import Path
import plistlib
import sys

from version import parse_tag


BUNDLE_ID = "com.acehinnnqru.pasket"
FEED_URL = "https://acehinnnqru.github.io/pasket/appcast.xml"


def configure(directory, tag, public_key):
    release = parse_tag(tag)
    if len(base64.b64decode(public_key, validate=True)) != 32:
        raise ValueError("Invalid Sparkle public key")
    info = {
        "PasketRelease": release.label,
        "SUFeedURL": FEED_URL,
        "SUPublicEDKey": public_key,
        "SUEnableAutomaticChecks": True,
        "SUAutomaticallyUpdate": False,
        "SUEnableDownloaderService": True,
        "SUEnableInstallerLauncherService": True,
        "SUVerifyUpdateBeforeExtraction": True,
        "SURequireSignedFeed": True,
        "SURequireFeedBundleIdentifier": True,
        "SUAllowsPackageUpdates": False,
    }
    (directory / "Direct.plist").write_bytes(plistlib.dumps(info))
    entitlements = plistlib.loads(Path("pasket/pasket.entitlements").read_bytes())
    entitlements["com.apple.security.temporary-exception.mach-lookup.global-name"] = [
        "$(PRODUCT_BUNDLE_IDENTIFIER)-spks", "$(PRODUCT_BUNDLE_IDENTIFIER)-spki"
    ]
    (directory / "Direct.entitlements").write_bytes(plistlib.dumps(entitlements))


if __name__ == "__main__":
    configure(Path(sys.argv[1]), sys.argv[2], sys.argv[3])
