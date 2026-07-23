#!/usr/bin/env bash
set -euo pipefail

REPOSITORY="sooneocean/memory-pressure-monitor"
APP_PATH="/Applications/Memory Guard.app"
VERSION="0.1.2"
DRY_RUN=false

usage() {
  cat <<'EOF'
Usage: install-local.sh [--version VERSION] [--dry-run]

Downloads a Memory Guard personal-test installer from the trusted GitHub
repository, verifies its SHA-256 checksum, and installs it into /Applications.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2:?--version requires a value}"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
  echo "Version must look like 1.2.3 or 1.2.3-beta.1" >&2
  exit 2
fi

PKG_NAME="MemoryGuard-$VERSION.pkg"
CHECKSUM_NAME="MemoryGuard-$VERSION-SHA256SUMS.txt"
RELEASE_URL="https://github.com/$REPOSITORY/releases/download/v$VERSION"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/memory-guard-install.XXXXXX")"
PKG_PATH="$WORK_DIR/$PKG_NAME"
CHECKSUM_PATH="$WORK_DIR/$CHECKSUM_NAME"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

download() {
  curl --fail --location --proto '=https' --tlsv1.2 --retry 3 --silent --show-error "$1" --output "$2"
}

echo "Memory Guard personal-test installer"
echo "Version: $VERSION"
echo "Install target: $APP_PATH"
echo "Downloading trusted release assets from ${REPOSITORY}…"
download "$RELEASE_URL/$PKG_NAME" "$PKG_PATH"
download "$RELEASE_URL/$CHECKSUM_NAME" "$CHECKSUM_PATH"

EXPECTED_HASH="$(awk -v name="$PKG_NAME" '$2 == name { print $1; exit }' "$CHECKSUM_PATH")"
if [[ ! "$EXPECTED_HASH" =~ ^[A-Fa-f0-9]{64}$ ]]; then
  echo "Checksum manifest does not contain a valid SHA-256 entry for $PKG_NAME." >&2
  exit 1
fi

ACTUAL_HASH="$(shasum -a 256 "$PKG_PATH" | awk '{print $1}')"
EXPECTED_HASH_NORMALIZED="$(printf '%s' "$EXPECTED_HASH" | tr '[:upper:]' '[:lower:]')"
ACTUAL_HASH_NORMALIZED="$(printf '%s' "$ACTUAL_HASH" | tr '[:upper:]' '[:lower:]')"
if [[ "$EXPECTED_HASH_NORMALIZED" != "$ACTUAL_HASH_NORMALIZED" ]]; then
  echo "Checksum verification failed; the installer was not run." >&2
  exit 1
fi

echo "SHA-256 verified: $ACTUAL_HASH"

if [[ "$DRY_RUN" == true ]]; then
  echo "Dry run complete. The installer was not executed."
  exit 0
fi

# This touches only the temporary package downloaded above. It does not change
# Gatekeeper, SIP, or quarantine metadata elsewhere on the Mac.
xattr -d com.apple.quarantine "$PKG_PATH" 2>/dev/null || true

echo "macOS will now request your administrator password to install the app."
sudo installer -pkg "$PKG_PATH" -target /

if [[ ! -x "$APP_PATH/Contents/MacOS/MemoryGuard" ]]; then
  echo "Installer completed but the expected app was not found at $APP_PATH." >&2
  exit 1
fi

echo "Installed successfully: $APP_PATH"
