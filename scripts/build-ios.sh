#!/bin/bash
# Resolve and patch the pinned SDK before Xcode plans the build.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PACKAGE_DIR="${IRPC_PACKAGE_DIR:-$ROOT_DIR/build/SourcePackages}"
DERIVED_DIR="${IRPC_DERIVED_DATA:-$ROOT_DIR/build/DerivedData}"
cd "$ROOT_DIR"
xcodebuild -resolvePackageDependencies -onlyUsePackageVersionsFromResolvedFile -project iRPC.xcodeproj -scheme iRPC -clonedSourcePackagesDirPath "$PACKAGE_DIR"
SDK_SOURCE="$(find "$PACKAGE_DIR/checkouts" -path '*/Sources/DiscordSocialKit/DiscordSocialKit.swift' -print -quit)"
if [[ -z "$SDK_SOURCE" ]]; then
  echo "error: DiscordSocialKit source not found in $PACKAGE_DIR/checkouts" >&2
  exit 1
fi
SDK_ROOT="$(dirname "$(dirname "$(dirname "$SDK_SOURCE")")")"
EXPECTED_REVISION="$(python3 -c 'import json; d=json.load(open("iRPC.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")); print(next(p["state"]["revision"] for p in d["pins"] if p["identity"] == "discordsocialkit"))')"
ACTUAL_REVISION="$(git -C "$SDK_ROOT" rev-parse HEAD)"
if [[ "$ACTUAL_REVISION" != "$EXPECTED_REVISION" ]]; then
  echo "error: DiscordSocialKit revision mismatch: expected $EXPECTED_REVISION, found $ACTUAL_REVISION" >&2
  exit 1
fi
python3 scripts/patch-discord-sdk.py "$SDK_SOURCE"
xcodebuild -clonedSourcePackagesDirPath "$PACKAGE_DIR" -disableAutomaticPackageResolution -skipPackageUpdates -project iRPC.xcodeproj -scheme iRPC -configuration "${IRPC_CONFIGURATION:-Release}" -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED_DIR" "$@" build
