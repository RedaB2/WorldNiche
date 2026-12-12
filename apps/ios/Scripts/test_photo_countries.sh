#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-photo-countries.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries.json,GlobeCountries.geojson} "$check_dir/"
swiftc -swift-version 6 "$project_dir"/WorldNiche/Models/{Country,PhotoCountryIndex}.swift \
    "$project_dir/Tests/PhotoCountryIndexChecks.swift" -o "$check_dir/photo-country-checks"
"$check_dir/photo-country-checks"
