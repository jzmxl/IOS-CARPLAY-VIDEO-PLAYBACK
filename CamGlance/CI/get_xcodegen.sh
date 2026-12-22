#!/usr/bin/env bash
# Fetches a pinned XcodeGen binary. Much faster than Homebrew on GitHub's Intel Macs.
set -euo pipefail
VERSION=2.49.1
SHA=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
cd "$RUNNER_TEMP"
curl -fsSL -o xcodegen.zip "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"
echo "$SHA  xcodegen.zip" | shasum -a 256 -c -
unzip -q xcodegen.zip
echo "$RUNNER_TEMP/xcodegen/bin" >> "$GITHUB_PATH"
