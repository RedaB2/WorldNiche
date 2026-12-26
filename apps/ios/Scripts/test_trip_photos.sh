#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-trip-photos.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries,photo-time-zones}.json "$check_dir/"
swiftc -O -whole-module-optimization -num-threads 3 -swift-version 6 \
  "$project_dir"/WorldNiche/Models/{Country,PhotoCalendar,PhotoCountryScan,PhotoVisitReview,TravelVisit,TravelPhotoStore,TravelStore}.swift \
  "$project_dir"/WorldNiche/Models/{CountryRatings,JournalCountry,PassportSummary,TravelReplay,ReplayTripFinder,TripPhotoSearch}.swift \
  "$project_dir/Tests/TripPhotoChecks.swift" -o "$check_dir/trip-photo-checks"
TMPDIR="$check_dir/" "$check_dir/trip-photo-checks"
