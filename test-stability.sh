#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${WINDOW_NEST_BUILD_DIR:-$PWD/../../work/build}"
mkdir -p "$BUILD/module-cache"
xcrun swiftc -swift-version 5 -O -parse-as-library -module-cache-path "$BUILD/module-cache" \
 Sources/WindowRecord.swift Sources/WindowControls.swift Sources/WindowObservationInbox.swift Sources/DesktopDirectoryMonitor.swift Tests/StabilityTests.swift \
 -framework AppKit -framework ApplicationServices -o "$BUILD/StabilityTests"
"$BUILD/StabilityTests"
