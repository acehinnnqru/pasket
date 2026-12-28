#!/usr/bin/env python3
"""Exercise distribution configuration without credentials or Apple services."""

from copy import deepcopy
from datetime import datetime, timedelta
import hashlib
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest

from testflight import export_options, validate_profile


TEAM = "TESTTEAM01"
BUNDLE = "com.acehinnnqru.pasket"
CERTIFICATE = b"synthetic distribution certificate"
IDENTITY = hashlib.sha1(CERTIFICATE).hexdigest().upper()
PROFILE_UUID = "EBCB02F9-424B-4D99-A923-F05EC6BAA707"


class TestDistributionProfile(unittest.TestCase):
    def setUp(self):
        self.profile = {
            "UUID": PROFILE_UUID,
            "TeamIdentifier": [TEAM],
            "ApplicationIdentifierPrefix": ["LEGACYPREFIX"],
            "Platform": ["OSX"],
            "ExpirationDate": datetime.now() + timedelta(days=30),
            "DeveloperCertificates": [CERTIFICATE],
            "Entitlements": {"com.apple.application-identifier": f"LEGACYPREFIX.{BUNDLE}"},
        }

    def validate(self, profile=None):
        return validate_profile(self.profile if profile is None else profile, TEAM, BUNDLE, IDENTITY)

    def test_accepts_matching_mac_profile_with_legacy_prefix(self):
        self.assertEqual(self.validate(), PROFILE_UUID)

    def test_rejects_wrong_team_platform_expiration_and_certificate(self):
        for key, value in (
            ("TeamIdentifier", ["OTHERTEAM"]),
            ("Platform", ["iOS"]),
            ("ExpirationDate", datetime.now() - timedelta(days=1)),
            ("ExpirationDate", None),
            ("DeveloperCertificates", [b"another certificate"]),
            ("UUID", "../../profile"),
        ):
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                self.validate({**self.profile, key: value})

    def test_rejects_development_and_developer_id_profiles(self):
        for key, value in (("ProvisionedDevices", []), ("ProvisionsAllDevices", True)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.validate({**self.profile, key: value})
        for key in ("get-task-allow", "com.apple.security.get-task-allow"):
            profile = deepcopy(self.profile)
            profile["Entitlements"][key] = True
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.validate(profile)

    def test_rejects_wrong_bundle_and_wildcard_profiles(self):
        for app_id in ("LEGACYPREFIX.*", "LEGACYPREFIX.another.app", f"OTHERPREFIX.{BUNDLE}"):
            profile = deepcopy(self.profile)
            profile["Entitlements"]["com.apple.application-identifier"] = app_id
            with self.subTest(app_id=app_id), self.assertRaises(ValueError):
                self.validate(profile)

    def test_preserves_tagged_build_number_and_both_signing_identities(self):
        options = export_options(TEAM, BUNDLE, PROFILE_UUID, IDENTITY, "INSTALLER_HASH", "v1.0.0")
        self.assertFalse(options["testFlightInternalTestingOnly"])
        self.assertFalse(options["manageAppVersionAndBuildNumber"])
        self.assertEqual(options["method"], "app-store-connect")
        self.assertEqual(options["destination"], "upload")
        self.assertEqual(options["signingStyle"], "manual")
        self.assertEqual(options["signingCertificate"], IDENTITY)
        self.assertEqual(options["installerSigningCertificate"], "INSTALLER_HASH")
        self.assertEqual(options["provisioningProfiles"], {BUNDLE: PROFILE_UUID})
        self.assertEqual(options["teamID"], TEAM)

    def test_only_alpha_is_restricted_to_internal_testflight(self):
        for tag in ("v1.2.3-alpha.1", "v1.2.3-beta.1", "v1.2.3-rc.1", "v1.2.3"):
            options = export_options(TEAM, BUNDLE, PROFILE_UUID, IDENTITY, "INSTALLER_HASH", tag)
            self.assertEqual(options["testFlightInternalTestingOnly"], tag == "v1.2.3-alpha.1")


class TestUploadGuard(unittest.TestCase):
    def test_distribution_files_are_readable_without_exposing_credentials(self):
        script = Path(__file__).with_name("upload-testflight.sh").read_text()
        build = script[script.index("distribution_build() ("):script.index("\nfor variable in")]
        permissions = script[script.index("# Copied inputs can retain private modes"):
                             script.index('\narchitectures="')]
        with tempfile.TemporaryDirectory(prefix="pasket-testflight-permissions-") as directory:
            result = subprocess.run(
                ["/bin/bash", "-euc", build + '''
umask 077
work_directory="$1"
app_path="$work_directory/pasket.app"
printf 'synthetic private key' > "$work_directory/AuthKey.p8"
xcodebuild() {
  mkdir -p "$app_path/Contents/MacOS"
  printf 'synthetic resource' > "$app_path/Contents/Info.plist"
  printf 'synthetic executable' > "$app_path/Contents/MacOS/pasket"
  chmod u+x "$app_path/Contents/MacOS/pasket"
}
distribution_build -archivePath "$work_directory/pasket.xcarchive" archive
# Model a copied input whose original private mode survives the build.
printf 'synthetic profile' > "$app_path/Contents/embedded.provisionprofile"
''' + permissions + '''
xcodebuild() {
  mkdir "$work_directory/export"
  printf 'synthetic package' > "$work_directory/export/pasket.pkg"
}
distribution_build -exportArchive
printf 'synthetic credential' > "$work_directory/credential-after-build"
''', "permissions-test", directory],
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            root = Path(directory)
            for name in ("AuthKey.p8", "credential-after-build"):
                self.assertEqual(stat.S_IMODE((root / name).stat().st_mode), 0o600)
            for name in ("pasket.app", "pasket.app/Contents", "pasket.app/Contents/MacOS",
                         "pasket.app/Contents/MacOS/pasket", "export"):
                self.assertEqual(stat.S_IMODE((root / name).stat().st_mode), 0o755, name)
            for name in ("pasket.app/Contents/Info.plist", "pasket.app/Contents/embedded.provisionprofile",
                         "export/pasket.pkg"):
                self.assertEqual(stat.S_IMODE((root / name).stat().st_mode), 0o644, name)

    def run_script(self, env):
        script = Path(__file__).with_name("upload-testflight.sh")
        return subprocess.run(
            ["/bin/bash", "-c", 'security() { echo "UNEXPECTED_SECURITY_CALL" >&3; return 99; }; source "$1"',
             "guard-test", str(script)], env=env, capture_output=True, text=True,
        )

    def test_refuses_local_and_unknown_runner_contexts(self):
        for env in ({}, {"GITHUB_ACTIONS": "true", "RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "unknown"}):
            with self.subTest(env=env):
                result = self.run_script(env)
                self.assertNotEqual(result.returncode, 0)
                self.assert_preflight_failure(result)

    def test_self_hosted_requires_explicit_keychain_password(self):
        result = self.run_script({"GITHUB_ACTIONS": "true", "RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "self-hosted"})
        self.assertNotEqual(result.returncode, 0)
        self.assert_preflight_failure(result)

    def test_missing_credentials_fail_before_any_keychain_changes(self):
        result = self.run_script({"GITHUB_ACTIONS": "true", "RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "github-hosted"})
        self.assertNotEqual(result.returncode, 0)
        self.assert_preflight_failure(result)

    def assert_preflight_failure(self, result):
        self.assertEqual(result.stdout.splitlines(), [
            "Distribution preflight: started",
            "Distribution preflight: failed (configuration)",
        ])
        self.assertEqual(result.stderr, "")

    def test_identity_validation_rejects_missing_and_duplicate_identity_types(self):
        script = Path(__file__).with_name("upload-testflight.sh").read_text()
        validation = script[script.index("# Installer identities are not code-signing identities;"):
                            script.index("\ndistribution_stage provisioning")]
        app = f'  1) {"A" * 40} "Apple Distribution: Example (TESTTEAM01)"'
        legacy_app = f'  1) {"B" * 40} "3rd Party Mac Developer Application: Example (TESTTEAM01)"'
        installer = f'  2) {"C" * 40} "3rd Party Mac Developer Installer: Example (TESTTEAM01)"'
        alternate_installer = f'  2) {"D" * 40} "Mac Installer Distribution: Example (TESTTEAM01)"'
        unrelated = f'  3) {"E" * 40} "Developer ID Application: Example (TESTTEAM01)"'
        other_team = f'  1) {"F" * 40} "Apple Distribution: Example (OTHERTEAM1)"'
        for identities, expected in (
            (f"{app}\n{installer}\n{unrelated}", 0),
            (f"{legacy_app}\n{alternate_installer}", 0),
            (installer, 1),
            (app, 1),
            ("0 valid identities found", 1),
            (unrelated, 1),
            (f"{app}\n{legacy_app}\n{installer}", 1),
            (f"{app}\n{installer}\n{alternate_installer}", 1),
            (f"{other_team}\n{installer}", 1),
        ):
            with self.subTest(identities=identities):
                # Exercise selection without importing credentials or accessing a keychain.
                result = subprocess.run(
                    ["/bin/bash", "-euc", 'security() { printf "%s\\n" "$TEST_IDENTITIES"; }\n'
                     'signing_keychain_ready() { echo READY_FOR_REUSE; }\n'
                     'APPLE_TEAM_ID=TESTTEAM01\nkeychain_path=synthetic-keychain\n' + validation],
                    env={**os.environ, "TEST_IDENTITIES": identities}, capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertEqual(result.stdout, "READY_FOR_REUSE\n" if expected == 0 else "")

    def test_cleanup_before_profile_installation_works_in_macos_bash(self):
        script = Path(__file__).with_name("upload-testflight.sh").read_text()
        cleanup = script[script.index("cleanup() {\n"):script.index("\ntrap cleanup EXIT")]
        with tempfile.TemporaryDirectory(prefix="pasket-testflight-test-") as directory:
            work = Path(directory) / "credentials"
            work.mkdir()
            (work / "AuthKey.p8").write_text("synthetic private key")
            result = subprocess.run(
                ["/bin/bash", "-uc", cleanup + '\nsigning_keychain_cleanup() { return 0; }\n'
                 'distribution_finish() { :; }\ndistribution_stage() { :; }\n'
                 'work_directory="$1"\nprofile_paths=()\ncleanup', "cleanup-test", str(work)],
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(work.exists(), "Decoded credentials must be deleted on early failures.")

    def test_cleanup_reports_failure_and_preserves_original_exit_status(self):
        for name in ("release-macos.sh", "upload-testflight.sh"):
            script = Path(__file__).with_name(name).read_text()
            cleanup = script[script.index("cleanup() {\n"):script.index("\ntrap cleanup EXIT")]
            for prior_status, expected in ((0, 1), (42, 42)):
                with self.subTest(script=name, prior_status=prior_status), tempfile.TemporaryDirectory() as directory:
                    work = Path(directory) / "credentials"
                    work.mkdir()
                    (work / "AuthKey.p8").write_text("synthetic private key")
                    result = subprocess.run(
                        ["/bin/bash", "-uc", cleanup + '\nsigning_keychain_cleanup() { return 1; }\n'
                         'distribution_finish() { :; }\ndistribution_stage() { :; }\n'
                         'work_directory="$1"\nprofile_paths=()\n(exit "$2")\ncleanup',
                         "cleanup-test", str(work), str(prior_status)], capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, expected, result.stderr)
                    self.assertFalse(work.exists())

    def test_developer_id_selection_requires_one_valid_identity_for_the_team(self):
        script = Path(__file__).with_name("release-macos.sh").read_text()
        validation = script[script.index("# Select a certificate from this keychain"):
                            script.index("\ndistribution_stage build")]
        identity = f'  1) {"A" * 40} "Developer ID Application: Example (TESTTEAM01)"'
        other_team = f'  2) {"B" * 40} "Developer ID Application: Example (OTHERTEAM1)"'
        duplicate = f'  3) {"C" * 40} "Developer ID Application: Example (TESTTEAM01)"'
        for identities, expected in ((identity, 0), (f"{identity}\n{other_team}", 0),
                                     (other_team, 1), (f"{identity}\n{duplicate}", 1), ("0 valid identities found", 1)):
            with self.subTest(identities=identities):
                result = subprocess.run(
                    ["/bin/bash", "-euc", 'security() { printf "%s\\n" "$TEST_IDENTITIES"; }\n'
                     'signing_keychain_ready() { echo READY_FOR_REUSE; }\n'
                     'APPLE_TEAM_ID=TESTTEAM01\nkeychain_path=synthetic-keychain\n' + validation],
                    env={**os.environ, "TEST_IDENTITIES": identities}, capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertEqual("READY_FOR_REUSE" in result.stdout, expected == 0)

    def test_notarization_reports_status_without_apple_diagnostics(self):
        script = Path(__file__).with_name("release-macos.sh").read_text()
        notarize = script[script.index("notarize() {"):script.index("# ZIP files cannot carry")]
        logger = Path(__file__).with_name("distribution-log.sh")
        for status, tool_exit, expected, report in (
            ("Accepted", "0", 0, "succeeded"),
            ("Invalid", "0", 1, "failed (notarization-result)"),
            ("", "1", 1, "failed (notarization-request)"),
        ):
            with self.subTest(status=status, tool_exit=tool_exit), tempfile.TemporaryDirectory() as directory:
                result = subprocess.run(
                    ["/bin/bash", "-euc", '''
source "$1"
work_directory="$2"
key_path=synthetic-key-path
APPLE_API_KEY_ID=synthetic-key-id
APPLE_API_ISSUER_ID=synthetic-issuer
xcrun() {
  printf 'Apple diagnostic: synthetic identity and submission ID\\n' >&2
  printf '{"id":"synthetic-submission","status":"%s"}\\n' "$NOTARY_STATUS"
  return "$NOTARY_EXIT"
}
plutil() { printf '%s\\n' "$NOTARY_STATUS"; }
''' + notarize + '''
distribution_stage app-notarization packaging
notarize synthetic.zip app
''', "notarization-test", str(logger), directory],
                    env={**os.environ, "NOTARY_STATUS": status, "NOTARY_EXIT": tool_exit},
                    capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertEqual(result.stdout.splitlines(), [
                    "Distribution app-notarization: started",
                    f"Distribution app-notarization: {report}",
                ])
                self.assertEqual(result.stderr, "")

    def test_profile_installation_preserves_existing_files_and_cleans_only_its_own_copy(self):
        script = Path(__file__).with_name("upload-testflight.sh").read_text()
        installation = script[script.index("# Support both current Xcode"):
                              script.index("\ndistribution_stage archive")]
        # Redirect only the profile destinations in this isolated code fragment.
        installation = installation.replace(
            '"$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"',
            '"$fixture_directory/profiles"',
        )
        self.assertNotIn("$HOME", installation)
        for existing in ("missing", "identical", "different", "symlink"):
            with self.subTest(existing=existing), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                work = root / "work"
                profiles = root / "profiles"
                work.mkdir()
                profiles.mkdir()
                (work / "profile.provisionprofile").write_text("new profile")
                destination = profiles / f"{PROFILE_UUID}.provisionprofile"
                if existing in ("identical", "different"):
                    destination.write_text("new profile" if existing == "identical" else "existing profile")
                elif existing == "symlink":
                    destination.symlink_to(work / "profile.provisionprofile")
                result = subprocess.run(
                    ["/bin/bash", "-euc", 'fixture_directory="$1"\nwork_directory="$1/work"\n'
                     'profile_uuid="$2"\nprofile_paths=()\n' + installation + '''
printf 'installed=%s\\n' "${#profile_paths[@]}"
if [[ ${#profile_paths[@]} -gt 0 ]]; then
  for installed_profile in "${profile_paths[@]}"; do rm "$installed_profile"; done
fi
''', "profile-test", str(root), PROFILE_UUID], capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, 0 if existing in ("missing", "identical") else 1,
                                 result.stderr)
                if existing == "missing":
                    self.assertIn("installed=1", result.stdout)
                    self.assertFalse(destination.exists())
                elif existing == "identical":
                    self.assertIn("installed=0", result.stdout)
                    self.assertEqual(destination.read_text(), "new profile")
                elif existing == "different":
                    self.assertEqual(destination.read_text(), "existing profile")
                else:
                    self.assertTrue(destination.is_symlink())


if __name__ == "__main__":
    unittest.main()
