#!/usr/bin/env bash
# Builds an UNSIGNED .ipa for AppDB (AppDB re-signs it with your UDID Registrations
# certificate + profile). Usage: ./scripts/build_ipa.sh [DrivePlay|DrivePlayCarPlay]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="${1:-DrivePlay}"
OUT="$ROOT/build"
DERIVED="$OUT/DerivedData-$TARGET"

[ -d "$ROOT/DrivePlay/DrivePlay.xcodeproj" ] || "$ROOT/scripts/bootstrap.sh"

SDK_VER="$(xcrun --sdk iphoneos --show-sdk-version)"
SWIFT_DEFS=""
if [ "$(printf '%s\n26.4\n' "$SDK_VER" | sort -V | head -1)" = "26.4" ]; then
  SWIFT_DEFS="DRIVEPLAY_SDK_CP_VIDEO"
  echo "iOS SDK $SDK_VER: CarPlay video API enabled"
else
  echo "iOS SDK $SDK_VER (< 26.4): CarPlay video API NOT available in this SDK"
  if [ "$TARGET" = DrivePlayCarPlay ]; then
    echo "ERROR: DrivePlayCarPlay needs Xcode 26.4+ (iOS SDK 26.4+). Skipping."; exit 2
  fi
fi

rm -rf "$DERIVED" "$OUT/Payload"
mkdir -p "$OUT"
xcodebuild \
  -project "$ROOT/DrivePlay/DrivePlay.xcodeproj" \
  -target "$TARGET" \
  -configuration Release \
  -sdk iphoneos \
  -arch arm64 \
  SYMROOT="$DERIVED" \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS="\$(inherited) $SWIFT_DEFS" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build | { if [ -z "${CI:-}" ] && command -v xcpretty >/dev/null; then xcpretty; else cat; fi; }

APP="$DERIVED/Release-iphoneos/DrivePlay.app"
[ -d "$APP" ] || { echo "Build output not found at $APP"; exit 1; }

# Embed the entitlements request so the signer can see what this build asks for.
# (AppDB uses the entitlements from your provisioning profile; anything the profile
#  lacks is NOT granted. See docs/INSTALL.md.)
cp "$ROOT/DrivePlay/Config/$( [ "$TARGET" = DrivePlayCarPlay ] && echo DrivePlay-CarPlay || echo DrivePlay ).entitlements" \
   "$OUT/$TARGET.entitlements"

mkdir -p "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/"
IPA="$OUT/$TARGET-unsigned.ipa"
rm -f "$IPA"
(cd "$OUT" && zip -qry "$IPA" Payload)
rm -rf "$OUT/Payload"
echo
echo "Built $IPA"
echo "Upload it to AppDB (My Apps / Upload IPA) and install with your UDID Registrations signing identity."
