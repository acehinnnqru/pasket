#!/bin/bash
# Only direct builds need Sparkle. Use the upstream binary and its matching CLI.
set -euo pipefail
version=2.11.1
sha256=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
destination="${SPARKLE_DIR:?}"
mkdir -p "$destination"
archive="$destination/Sparkle.tar.xz"
curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 3 \
  "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive"
printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 --check
tar -xf "$archive" -C "$destination" ./Sparkle.framework ./bin ./LICENSE
