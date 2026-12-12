#!/usr/bin/env bash
# Deliberately crashes a disposable fixture. Use only a new simulator.
set -euo pipefail
cd "$(dirname "$0")/../../.."
probe="$PWD/outputs/sdk-smoke"
derived="$probe/Derived"
products="$derived/Build/Products/Debug-iphonesimulator"
modules="$derived/Build/Intermediates.noindex/GeneratedModuleMaps-iphonesimulator"
bundle="test.worldniche.analyticsfixture"
mkdir -p "$probe/WorldNiche.app"

# Build the pinned package with the app's actual traits. Reuse its objects
# in a separate test app with localhost access and no production configuration.
xcodebuild -project apps/ios/WorldNiche.xcodeproj -scheme WorldNiche \
    -derivedDataPath "$derived" -onlyUsePackageVersionsFromResolvedFile \
    -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -jobs 5 ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build > "$probe/build.log"
xcrun --sdk iphonesimulator swiftc -target arm64-apple-ios26.0-simulator \
    -swift-version 6 -g -D TRANSPORT_SMOKE -I "$products" \
    -Xcc "-fmodule-map-file=$modules/PHPLCrashReporter.modulemap" \
    -Xcc "-fmodule-map-file=$modules/phlibwebp.modulemap" \
    -Xcc "-fmodule-map-file=$modules/PostHogObjCExceptionSupport.modulemap" \
    apps/ios/Tests/PostHogSmoke.swift apps/ios/WorldNiche/Models/AnalyticsEvent.swift \
    apps/ios/WorldNiche/Services/{PostHogTransport,Telemetry}.swift \
    "$products"/{PostHog,PHPLCrashReporter,phlibwebp,PostHogObjCExceptionSupport}.o \
    -Xlinker -ObjC -lc++ -lz -o "$probe/WorldNiche"
cp "$probe/WorldNiche" "$probe/WorldNiche.app/WorldNiche"
python3 - "$probe" "$bundle" <<'PY'
from pathlib import Path
import plistlib
import sys
(Path(sys.argv[1]) / "WorldNiche.app/Info.plist").write_bytes(plistlib.dumps({
    "CFBundleIdentifier": sys.argv[2], "CFBundleExecutable": "WorldNiche", "CFBundleName": "Probe",
    "CFBundleVersion": "1", "CFBundleShortVersionString": "1", "CFBundlePackageType": "APPL",
    "MinimumOSVersion": "26.0", "CFBundleSupportedPlatforms": ["iPhoneSimulator"],
    "LSRequiresIPhoneOS": True, "UIDeviceFamily": [1], "UILaunchScreen": {},
    "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False},
    "NSAppTransportSecurity": {"NSAllowsLocalNetworking": True},
}))
PY
codesign --force --sign - "$probe/WorldNiche.app"

device="$(xcrun simctl create "WorldNiche-SDK-$$" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max \
    "${SMOKE_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}")"
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
xcrun simctl bootstatus "$device" -b > "$probe/boot.log"
xcrun simctl install "$device" "$probe/WorldNiche.app"
python3 apps/ios/Tests/PostHogSmoke.py "$probe" "$device" "$bundle"
