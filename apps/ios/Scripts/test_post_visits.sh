#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-post-visits.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries.json,GlobeCountries.geojson} "$check_dir/"
sources=("$project_dir"/WorldNiche/Models/{Country,PhotoCountryIndex,PostVisitDetector}.swift
         "$project_dir/Tests/PostVisitChecks.swift")
swiftc -swift-version 6 "${sources[@]}" -o "$check_dir/post-visit-checks"
"$check_dir/post-visit-checks"

# Exercise overlapping grace windows using the synthetic clock on the host.
swiftc -swift-version 6 -D DEBUG -D POST_VISIT_CHECKS "${sources[@]}" -o "$check_dir/post-visit-timing"
for mode in live simulated simulated-cold other; do
    "$check_dir/post-visit-timing" -worldniche-post-visits "$mode"
done
