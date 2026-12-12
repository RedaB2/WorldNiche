#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-post-visit-queue.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries.json,GlobeCountries.geojson} "$check_dir/"
swiftc -swift-version 6 -D DEBUG -D POST_VISIT_CHECKS \
  "$project_dir"/WorldNiche/Models/{Country,PhotoCountryIndex,PostVisitDetector,PostVisitQueue}.swift \
  "$project_dir/Tests/PostVisitQueueChecks.swift" -o "$check_dir/queue-checks"
"$check_dir/queue-checks"
# Exercise two simultaneous cancellation windows without waiting on a real clock.
"$check_dir/queue-checks" -worldniche-post-visits simulated-cold
