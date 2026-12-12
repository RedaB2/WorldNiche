#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-analytics.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 6 apps/ios/WorldNiche/{Models/AnalyticsEvent,Services/Telemetry}.swift \
  apps/ios/Tests/AnalyticsChecks.swift -o "$scratch/checks"
"$scratch/checks" "$@"
