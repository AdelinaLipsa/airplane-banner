#!/bin/bash
# Sign a locally-built .app with a self-signed certificate.
#
# Why this exists: macOS 26 / XProtect deletes ad-hoc-signed Electron apps the
# moment they launch, so an unsigned local build cannot be installed and run.
# Signing with any real certificate — even a self-signed one — is enough to stop
# the deletion. This is a LOCAL-ONLY workaround: a self-signed cert does not help
# anyone who downloads the app. Distribution still requires a Developer ID
# certificate plus Apple notarization.
#
# Usage: scripts/sign-local.sh "dist/mac-arm64/Airplane Banner.app" [identity]
#
# Bundles must be signed inner-to-outer. `codesign --deep` does not do this
# reliably and produces a Team ID mismatch between the main executable and the
# Electron Framework, which makes the app abort at launch with a dyld error.

set -euo pipefail

APP="${1:?usage: sign-local.sh <path-to-.app> [identity]}"
IDENTITY="${2:-Airplane Banner Local Signing}"

if [ ! -d "$APP" ]; then
  echo "error: no such app bundle: $APP" >&2
  exit 1
fi

if ! security find-identity -p codesigning | grep -qF "$IDENTITY"; then
  echo "error: signing identity not found in keychain: $IDENTITY" >&2
  echo "create one with scripts/make-local-cert.sh" >&2
  exit 1
fi

sign() {
  codesign --force --sign "$IDENTITY" --timestamp=none "$1"
}

echo "==> signing nested code inside: $APP"

# 1. Loose Mach-O objects (native node addons, dylibs).
while IFS= read -r -d '' f; do
  sign "$f"
done < <(find "$APP/Contents" \( -name '*.dylib' -o -name '*.so' -o -name '*.node' \) -print0)

# 2. Helper apps (renderer, GPU, plugin helpers).
while IFS= read -r -d '' helper; do
  sign "$helper"
done < <(find "$APP/Contents/Frameworks" -maxdepth 1 -name '*.app' -print0 2>/dev/null || true)

# 3. Frameworks — sign the versioned directory, not the symlink.
while IFS= read -r -d '' fw; do
  name="$(basename "$fw" .framework)"
  if [ -d "$fw/Versions/A" ]; then
    sign "$fw/Versions/A"
  else
    sign "$fw"
  fi
  # Helper binaries that live inside a framework (e.g. crashpad).
  while IFS= read -r -d '' inner; do
    sign "$inner"
  done < <(find "$fw" -type f -perm -111 -name 'chrome_crashpad_handler' -print0 2>/dev/null || true)
  echo "    framework: $name"
done < <(find "$APP/Contents/Frameworks" -maxdepth 1 -name '*.framework' -print0 2>/dev/null || true)

# 4. The outer bundle, last.
echo "==> signing outer bundle"
sign "$APP"

echo "==> verifying"
codesign --verify --strict --verbose=2 "$APP"
echo "OK: $APP is signed with '$IDENTITY'"
