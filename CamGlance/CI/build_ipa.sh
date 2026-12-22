#!/usr/bin/env bash
# Builds unsigned IPAs, ready for a signing service such as AppDB.
#   CamGlance.ipa             app with widgets and Drive Mode
#   CamGlance-phone-only.ipa  app alone, for profiles that can't sign widgets
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/build"
rm -rf "$OUT"; mkdir -p "$OUT"
xcodegen generate --quiet
xcodebuild -project CamGlance.xcodeproj -scheme CamGlance -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$OUT/dd" CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="${BUILD_NUMBER:-1}" build
APP="$OUT/dd/Build/Products/Release-iphoneos/CamGlance.app"

pack() { # name, keep-widgets
  local dir="$OUT/$1"; mkdir -p "$dir/Payload"; cp -R "$APP" "$dir/Payload/"
  [ "$2" = yes ] || rm -rf "$dir/Payload/CamGlance.app/PlugIns"
  (cd "$dir" && zip -qry "$OUT/$1.ipa" Payload)
}
pack CamGlance yes
pack CamGlance-phone-only no
ls -l "$OUT"/*.ipa
