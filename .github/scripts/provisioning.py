#!/usr/bin/env python3
"""Validate Pasket distribution profiles, signed iCloud access and TestFlight export options."""

from datetime import datetime, timezone
import hashlib
from pathlib import Path
import plistlib
import sys
import uuid


def check_icloud(entitlements, bundle_id, *, signed=False):
    container = f"iCloud.{bundle_id}"
    for key in ("icloud-container-identifiers", "ubiquity-container-identifiers"):
        allowed = entitlements.get("com.apple.developer." + key)
        if not isinstance(allowed, list) or container not in allowed or (signed and allowed != [container]):
            raise ValueError("The Pasket iCloud container must be authorized.")
    services = entitlements.get("com.apple.developer.icloud-services")
    if signed:
        if services != ["CloudDocuments"]:
            raise ValueError("The signed app must use iCloud Documents.")
    elif services != "*" and (not isinstance(services, list) or "CloudDocuments" not in services):
        raise ValueError("The profile must authorize iCloud Documents.")


def validate_profile(profile, team, bundle_id, signing_identity, *, channel):
    """Accept the requested distribution channel and its matching app identity only."""
    if channel not in ("app-store", "developer-id"):
        raise ValueError("Unknown distribution channel.")
    if profile.get("TeamIdentifier") != [team]:
        raise ValueError("The provisioning profile must belong to APPLE_TEAM_ID.")
    if "OSX" not in profile.get("Platform", []):
        raise ValueError("Use a macOS provisioning profile.")
    expiration = profile.get("ExpirationDate")
    if not isinstance(expiration, datetime) or expiration.replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
        raise ValueError("The provisioning profile is expired or has no expiration date.")
    entitlements = profile.get("Entitlements", {})
    app_id = entitlements.get("com.apple.application-identifier", entitlements.get("application-identifier"))
    prefixes = profile.get("ApplicationIdentifierPrefix", [])
    if app_id not in {f"{prefix}.{bundle_id}" for prefix in prefixes}:
        raise ValueError("The provisioning profile must match the explicit app bundle identifier.")
    if ("ProvisionedDevices" in profile or bool(profile.get("ProvisionsAllDevices")) != (channel == "developer-id")
            or entitlements.get("get-task-allow") or entitlements.get("com.apple.security.get-task-allow")):
        raise ValueError("Wrong provisioning profile for the distribution channel.")
    check_icloud(entitlements, bundle_id)
    certificates = {hashlib.sha1(cert).hexdigest().upper() for cert in profile.get("DeveloperCertificates", [])}
    if signing_identity.upper() not in certificates:
        raise ValueError("The distribution certificate must be included in the provisioning profile.")
    profile_uuid = profile.get("UUID", "")
    # The UUID becomes a filename and an Xcode build setting.
    if str(uuid.UUID(profile_uuid)).upper() != profile_uuid.upper():
        raise ValueError("Invalid provisioning profile UUID.")
    return profile_uuid


def export_options(team, bundle_id, profile_uuid, app_identity, installer_identity, tag):
    return {
        "method": "app-store-connect",
        "destination": "upload",
        "teamID": team,
        "signingStyle": "manual",
        "signingCertificate": app_identity,
        "installerSigningCertificate": installer_identity,
        "provisioningProfiles": {bundle_id: profile_uuid},
        # Preserve the build number reserved by the repository's release tag.
        "manageAppVersionAndBuildNumber": False,
        "testFlightInternalTestingOnly": "-alpha." in tag,
        "uploadSymbols": True,
    }


def verify_signed(profile, bundle_id, signed):
    allowed = profile["Entitlements"]
    app_id = allowed.get("com.apple.application-identifier", allowed.get("application-identifier"))
    if not app_id or signed.get("com.apple.application-identifier") != app_id:
        raise ValueError("The signed app ID must match the profile.")
    check_icloud(signed, bundle_id, signed=True)


def main():
    action, profile_path, *args = sys.argv[1:]
    profile = plistlib.loads(Path(profile_path).read_bytes())
    if action == "verify":
        bundle_id, signed_path = args
        verify_signed(profile, bundle_id, plistlib.loads(Path(signed_path).read_bytes()))
        return

    team, bundle_id, app_identity, *export_args = args
    profile_uuid = validate_profile(profile, team, bundle_id, app_identity, channel=action)
    if action == "app-store":
        installer_identity, output_path, tag = export_args
        options = export_options(team, bundle_id, profile_uuid, app_identity, installer_identity, tag)
        Path(output_path).write_bytes(plistlib.dumps(options))
    print(profile_uuid)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, TypeError, plistlib.InvalidFileException) as error:
        sys.exit(f"Provisioning configuration error: {error}")
