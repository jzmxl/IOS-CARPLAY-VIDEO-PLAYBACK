#!/usr/bin/env bash
# One-time setup on the Mac: checks Xcode, installs XcodeGen, generates DrivePlay.xcodeproj.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "Xcode is not installed or not selected. Install Xcode 26.4+ (27.x recommended) from the App Store, then run:"
  echo "  sudo xcode-select -s /Applications/Xcode.app && sudo xcodebuild -runFirstLaunch"
  exit 1
fi
echo "Using $(xcodebuild -version | head -1)"
SDK_VER="$(xcrun --sdk iphoneos --show-sdk-version)"
echo "iOS SDK $SDK_VER"
case "$SDK_VER" in
  1[0-9].*|2[0-5].*|26.[0-3]*) echo "WARNING: iOS SDK < 26.4 has no CPPlaybackConfiguration; the CarPlay target will not compile." ;;
esac

if ! command -v xcodegen >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    brew install xcodegen
  else
    echo "Install Homebrew (https://brew.sh) or XcodeGen (https://github.com/yonaskolb/XcodeGen) first."; exit 1
  fi
fi

cd "$ROOT/DrivePlay"
xcodegen generate
echo
echo "Generated $ROOT/DrivePlay/DrivePlay.xcodeproj"
echo "Next: ./scripts/build_ipa.sh            (sideload build, for AppDB)"
echo "      ./scripts/build_ipa.sh DrivePlayCarPlay   (needs a carplay-video profile to run)"
