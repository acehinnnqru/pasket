#!/usr/bin/env python3
"""Build a signed feed from published, signed GitHub releases, including retries."""

import base64
from datetime import datetime
from email.utils import format_datetime
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from xml.etree import ElementTree as ET

from updates import BUNDLE_ID
from version import CHANNELS, PROJECT, git, parse_tag, read_versions


SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)


def dmg_name(tag):
    return f"pasket-{tag}-universal.dmg"


def candidates(releases, expected_tag):
    """Keep the latest stable release and the latest test build if it is newer."""
    selected = {}
    found = False
    for entry in releases:
        tag = entry["tag_name"]
        assets = {asset["name"] for asset in entry["assets"]}
        if entry["draft"] or dmg_name(tag) + ".sig" not in assets:
            continue  # Also excludes releases predating Sparkle.
        version = parse_tag(tag)
        if version.channel not in CHANNELS:
            continue
        if dmg_name(tag) not in assets:
            raise ValueError("Signed release is missing the disk image")
        if tag == expected_tag:
            found = True
        channel = version.channel
        if channel not in selected or version > selected[channel][0]:
            selected[channel] = (version, entry)
    if not found:
        raise ValueError("Expected signed release is not published")
    if "test" in selected and "stable" in selected and selected["test"][0] < selected["stable"][0]:
        del selected["test"]
    return sorted(selected.values(), key=lambda item: item[0], reverse=True)


def feed(items):
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Pasket"
    ET.SubElement(channel, f"{{{SPARKLE}}}bundleIdentifier").text = BUNDLE_ID
    for version, entry, build, signature, size in items:
        item = ET.SubElement(channel, "item")
        ET.SubElement(item, "title").text = f"Pasket {version.label}"
        published = datetime.fromisoformat(entry["published_at"].replace("Z", "+00:00"))
        ET.SubElement(item, "pubDate").text = format_datetime(published, usegmt=True)
        ET.SubElement(item, f"{{{SPARKLE}}}version").text = str(build)
        ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version.label
        ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = "26.0"
        if version.channel != "stable":
            ET.SubElement(item, f"{{{SPARKLE}}}channel").text = version.channel
        notes = ET.SubElement(item, "description", {f"{{{SPARKLE}}}format": "markdown"})
        notes.text = entry.get("body") or f"Pasket {version.label}"
        url = f"https://github.com/acehinnnqru/pasket/releases/download/{version.tag}/{dmg_name(version.tag)}"
        ET.SubElement(item, "enclosure", {
            "url": url, "length": str(size), "type": "application/octet-stream",
            f"{{{SPARKLE}}}edSignature": signature,
        })
    ET.indent(rss)
    return ET.tostring(rss, encoding="utf-8", xml_declaration=True)


def sparkle(key, *args):
    tool = Path(os.environ["SPARKLE_DIR"]) / "bin/sign_update"
    return subprocess.run([tool, "--ed-key-file", "-", *args], input=key + "\n",
                          capture_output=True, text=True, check=True).stdout.strip()


def sign_disk_image(path, key):
    signature = sparkle(key, "-p", path)
    sparkle(key, "--verify", path, signature)
    path.with_suffix(".dmg.sig").write_text(signature + "\n")


def verified_item(version, entry, directory, key):
    tag = version.tag
    base, build = read_versions(git("show", f"refs/tags/{tag}:{PROJECT}"))
    if base != version.version:
        raise ValueError("Build number does not match release")
    disk = directory / dmg_name(tag)
    subprocess.run(["gh", "release", "download", tag, "--dir", directory,
                    "--pattern", disk.name, "--pattern", disk.name + ".sig"], check=True)
    signature = disk.with_suffix(".dmg.sig").read_text().strip()
    if len(base64.b64decode(signature, validate=True)) != 64:
        raise ValueError("Invalid Sparkle signature")
    sparkle(key, "--verify", disk, signature)
    return version, entry, build, signature, disk.stat().st_size


def publish(path, key, tag):
    pages = json.loads(subprocess.check_output([
        "gh", "api", "--paginate", "--slurp", "repos/{owner}/{repo}/releases?per_page=100",
    ]))
    releases = candidates([entry for page in pages for entry in page], tag)
    with tempfile.TemporaryDirectory() as work:
        items = [verified_item(version, entry, Path(work), key) for version, entry in releases]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(feed(items))
    sparkle(key, path)
    sparkle(key, "--verify", path)


if __name__ == "__main__":
    key = os.environ.pop("SPARKLE_PRIVATE_KEY").strip()
    if not key:
        sys.exit("Missing Sparkle key")
    target = Path(sys.argv[1])
    if target.suffix == ".dmg":
        sign_disk_image(target, key)
    else:
        publish(target, key, os.environ["RELEASE_TAG"])
