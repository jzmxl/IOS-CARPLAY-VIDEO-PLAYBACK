#!/usr/bin/env bash
# Inspect an IPA or a provisioning profile (read-only).
#   ./scripts/inspect.sh "com.lyntra.player_v1.1.6_und3fined.ipa"
#   ./scripts/inspect.sh "Development 2.mobileprovision"
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
f="$1"
case "$f" in
  *.mobileprovision)
    python3 -I "$ROOT/tools/inspect_ipa.py" profile "$f" --json "${f%.*}.profile.json"
    if command -v security >/dev/null; then echo; echo "(macOS) Signature check:"; security cms -D -i "$f" >/dev/null && echo "  CMS signature OK"; fi ;;
  *) python3 -I "$ROOT/tools/inspect_ipa.py" ipa "$f" --json "${f%.*}.report.json" ;;
esac
