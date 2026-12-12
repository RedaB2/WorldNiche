#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-arrivals.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries.json,GlobeCountries.geojson} "$check_dir/"
swiftc -swift-version 6 "$project_dir"/WorldNiche/Models/{Country,PhotoCountryIndex,ArrivalDetector}.swift \
    "$project_dir/Tests/ArrivalChecks.swift" -o "$check_dir/arrival-checks"
"$check_dir/arrival-checks"
