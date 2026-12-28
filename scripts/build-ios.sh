#!/bin/bash
# Resolve and patch the pinned SDK before Xcode plans the build.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PACKAGE_DIR="${IRPC_PACKAGE_DIR:-$ROOT_DIR/build/SourcePackages}"
DERIVED_DIR="${IRPC_DERIVED_DATA:-$ROOT_DIR/build/DerivedData}"
cd "$ROOT_DIR"
xcodebuild -resolvePackageDependencies -project iRPC.xcodeproj -scheme iRPC -clonedSourcePackagesDirPath "$PACKAGE_DIR"
SDK_SOURCE="$(find "$PACKAGE_DIR/checkouts" -path '*/Sources/DiscordSocialKit/DiscordSocialKit.swift' -print -quit)"
test -n "$SDK_SOURCE"
python3 scripts/patch-discord-sdk.py "$SDK_SOURCE"
xcodebuild -clonedSourcePackagesDirPath "$PACKAGE_DIR" -disableAutomaticPackageResolution -skipPackageUpdates -project iRPC.xcodeproj -scheme iRPC -configuration "${IRPC_CONFIGURATION:-Release}" -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED_DIR" "$@" build
