#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WHISPER_DIR="${ROOT_DIR}/Packages/whisper.cpp"

if [[ ! -d "${WHISPER_DIR}" ]]; then
  echo "Expected vendored whisper.cpp at ${WHISPER_DIR}" >&2
  exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "xcodebuild is unavailable. Install full Xcode and point xcode-select at it." >&2
  exit 1
fi

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "xcodebuild is present but not usable. Run:" >&2
  echo "  sudo xcode-select -switch /Applications/Xcode.app/Contents/Developer" >&2
  exit 1
fi

echo "Building whisper.xcframework from pinned whisper.cpp checkout..."
cd "${WHISPER_DIR}"
WHISPER_BUILD_MACOS_ONLY=1 ./build-xcframework.sh

echo
echo "Framework ready at:"
echo "  ${WHISPER_DIR}/build-apple/whisper.xcframework"
