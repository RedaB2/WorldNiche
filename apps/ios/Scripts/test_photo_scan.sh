#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-photo-scan.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries.json,GlobeCountries.geojson,photo-time-zones.json} "$check_dir/"
swiftc -swift-version 6 \
  "$project_dir"/WorldNiche/Models/{Country,PhotoCountryIndex,PhotoCalendar,PhotoCountryScan}.swift \
  "$project_dir/Tests/PhotoCountryScanChecks.swift" -o "$check_dir/photo-scan-checks"
TMPDIR="$check_dir/" "$check_dir/photo-scan-checks"
