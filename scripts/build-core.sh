#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="${ROOT_DIR}/core"
OUTPUT_XCFRAMEWORK="${ROOT_DIR}/ios/Frameworks/MihomoCore.xcframework"
GOMOBILE_TARGET="${GOMOBILE_TARGET:-ios}"

if ! command -v go >/dev/null 2>&1; then
  echo "Error: Go is not installed or not on PATH." >&2
  exit 1
fi

export PATH="$(go env GOPATH)/bin:${PATH}"

if ! command -v gomobile >/dev/null 2>&1; then
  echo "Installing gomobile and gobind..."
  go install golang.org/x/mobile/cmd/gomobile@latest
  go install golang.org/x/mobile/cmd/gobind@latest
  gomobile init
fi

mkdir -p "$(dirname "${OUTPUT_XCFRAMEWORK}")"
rm -rf "${OUTPUT_XCFRAMEWORK}"

cd "${CORE_DIR}"
echo "Resolving Go dependencies..."
go mod tidy
go get golang.org/x/mobile/bind@latest || true

echo "Building MihomoCore.xcframework for target: ${GOMOBILE_TARGET}..."
gomobile bind -v \
  -target="${GOMOBILE_TARGET}" \
  -iosversion=15.0 \
  -tags=with_gvisor \
  -ldflags="-s -w" \
  -o "${OUTPUT_XCFRAMEWORK}" \
  .

echo "Successfully built ${OUTPUT_XCFRAMEWORK}"
