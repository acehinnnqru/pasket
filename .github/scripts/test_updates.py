#!/usr/bin/env python3
"""Exercise both channels without publishing releases or using production keys."""

import base64
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from xml.etree import ElementTree as ET

from appcast import candidates, dmg_name, feed, sign_disk_image, sparkle, SPARKLE
from updates import BUNDLE_ID, configure


NS = {"s": SPARKLE}


def release(tag, draft=False):
    return {
        "tag_name": tag,
        "draft": draft,
        "published_at": "2026-12-01T12:00:00Z",
        "body": "## Faster search\n\n- Preview `<text>` & [more](https://example.com/)",
        "assets": [{"name": dmg_name(tag) + suffix} for suffix in ("", ".sig")],
    }


def items(tags, expected):
    entries = [release(tag) for tag in tags]
    return [v.tag for v, _ in candidates(entries, expected)]


class TestFeed(unittest.TestCase):
    @unittest.skipUnless(Path("/System/Applications/Calculator.app").exists(), "Requires a signed macOS app")
    def test_release_entitlements_are_a_readable_plist(self):
        script = Path(__file__).with_name("release-macos.sh").read_text()
        command = next(line for line in script.splitlines() if line.startswith("codesign -d --entitlements "))
        with tempfile.TemporaryDirectory() as work:
            subprocess.run(
                ["/bin/bash", "-euc", command],
                env={**os.environ, "app_path": "/System/Applications/Calculator.app", "work_directory": work},
                capture_output=True, check=True,
            )
            entitlements = plistlib.loads((Path(work) / "signed.plist").read_bytes())
            self.assertIsInstance(entitlements, dict)
            self.assertTrue(entitlements)

    def test_selection_does_not_regress_on_late_retries(self):
        tags = ["v1.2.0-test.10", "v1.2.0-test.9", "v1.1.0", "v1.1.0-test.11", "v1.0.0"]
        self.assertEqual(items(tags, "v1.1.0"), ["v1.2.0-test.10", "v1.1.0"])
        self.assertEqual(items(["v1.2.0"] + tags, "v1.2.0-test.9"), ["v1.2.0"])
        self.assertEqual(items(["v1.3.0"] + tags, "v1.2.0-test.10"), ["v1.3.0"])

    def test_unsigned_draft_and_retired_channels_are_excluded(self):
        old = release("v1.0.0")
        old["assets"].pop()
        data = [old, release("v1.1.0-test.2", draft=True)]
        data.extend(release(f"v1.1.0-{channel}.1") for channel in ("alpha", "beta", "rc"))
        for entry in data:
            with self.assertRaises(ValueError):
                candidates(data, entry["tag_name"])
        data.append(release("v1.1.0-test.1"))
        self.assertEqual([v.tag for v, _ in candidates(data, "v1.1.0-test.1")], ["v1.1.0-test.1"])
        data[-1]["assets"].pop(0)
        with self.assertRaises(ValueError):
            candidates(data, "v1.1.0-test.1")

    def test_xml_uses_numeric_build_and_only_labels_the_test_channel(self):
        preview = "v1.3.0-test.2"
        selected = candidates([release("v1.2.2"), release(preview)], preview)
        xml = feed([(v, data, build, "sig", 123) for (v, data), build in zip(selected, [22, 19])])
        channel = ET.fromstring(xml).find("channel")
        self.assertEqual(channel.findtext("s:bundleIdentifier", namespaces=NS), BUNDLE_ID)
        test, stable = channel.findall("item")
        self.assertEqual(test.findtext("s:channel", namespaces=NS), "test")
        self.assertIsNone(stable.find("s:channel", NS))
        self.assertEqual(test.findtext("s:version", namespaces=NS), "22")
        self.assertEqual(test.findtext("s:shortVersionString", namespaces=NS), preview[1:])
        self.assertEqual(test.findtext("description"), release(preview)["body"])
        for item in (test, stable):
            self.assertEqual(item.find("description").get(f"{{{SPARKLE}}}format"), "markdown")
        enclosure = test.find("enclosure")
        self.assertTrue(enclosure.get("url").endswith(f"/{preview}/{dmg_name(preview)}"))
        self.assertEqual(enclosure.get(f"{{{SPARKLE}}}edSignature"), "sig")
        self.assertEqual(enclosure.get("length"), "123")

    def test_only_direct_configuration_requests_sparkle_services(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            configure(root, "v1.2.3-test.2", base64.b64encode(bytes(32)).decode())
            info = plistlib.loads((root / "Direct.plist").read_bytes())
            self.assertEqual(info["PasketRelease"], "1.2.3-test.2")
            for key in ("SUEnableDownloaderService", "SUEnableInstallerLauncherService",
                        "SUEnableAutomaticChecks", "SURequireSignedFeed",
                        "SUVerifyUpdateBeforeExtraction", "SURequireFeedBundleIdentifier"):
                self.assertTrue(info[key])
            self.assertFalse(info["SUAutomaticallyUpdate"])
            base = plistlib.loads(Path("pasket/pasket.entitlements").read_bytes())
            direct = plistlib.loads((root / "Direct.entitlements").read_bytes())
            services = direct.pop("com.apple.security.temporary-exception.mach-lookup.global-name")
            self.assertEqual(services, ["$(PRODUCT_BUNDLE_IDENTIFIER)-spks", "$(PRODUCT_BUNDLE_IDENTIFIER)-spki"])
            self.assertNotIn("com.apple.security.network.client", direct)
            self.assertEqual(direct, base)
            with self.assertRaises(ValueError):
                configure(root, "v1.2.3", "BAD!")

    @unittest.skipUnless(os.environ.get("SPARKLE_DIR"), "Run prepare-sparkle.sh to test signatures")
    def test_sign_and_verify_real_sparkle_formats(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            key = base64.b64encode(os.urandom(32)).decode()
            version, entry = candidates([release("v1.2.3")], "v1.2.3")[0]
            disk = root / dmg_name(version.tag)
            disk.write_bytes(b"test archive")
            sign_disk_image(disk, key)
            signature = disk.with_suffix(".dmg.sig").read_text().strip()
            xml = root / "appcast.xml"
            xml.write_bytes(feed([(version, entry, 20, signature, disk.stat().st_size)]))
            sparkle(key, xml)
            sparkle(key, "--verify", xml)
            xml.write_bytes(xml.read_bytes().replace(b"Faster", b"Slower"))
            disk.write_bytes(b"changed archive")
            with self.assertRaises(subprocess.CalledProcessError):
                sparkle(key, "--verify", disk, signature)
            with self.assertRaises(subprocess.CalledProcessError):
                sparkle(key, "--verify", xml)


if __name__ == "__main__":
    unittest.main()
