#!/usr/bin/env bash
# Builds an UNSIGNED .ipa for AppDB (AppDB re-signs it with your UDID Registrations
# certificate + profile). Usage: ./scripts/build_ipa.sh [DrivePlay|DrivePlayCarPlay]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="${1:-DrivePlay}"
OUT="$ROOT/build"
DERIVED="$OUT/DerivedData-$TARGET"

[ -d "$ROOT/DrivePlay/DrivePlay.xcodeproj" ] || "$ROOT/scripts/bootstrap.sh"

rm -rf "$DERIVED" "$OUT/Payload"
mkdir -p "$OUT"
xcodebuild \
  -project "$ROOT/DrivePlay/DrivePlay.xcodeproj" \
  -target "$TARGET" \
  -configuration Release \
  -sdk iphoneos \
  -arch arm64 \
  SYMROOT="$DERIVED" \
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
