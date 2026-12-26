#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-replay-checks.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries.json,photo-time-zones.json,GlobeCountries.geojson} "$check_dir/"
swiftc -O -whole-module-optimization -num-threads 3 -swift-version 6 \
  ${WORLDNICHE_LOCAL_FIXTURES:+"$project_dir/Tests/LocalFixtureStorage.swift"} \
  "$project_dir"/WorldNiche/Models/{Country,PhotoCalendar,PhotoCountryScan,PhotoVisitReview,TravelVisit,TravelPhotoStore,TravelStore,PassportSummary}.swift \
  "$project_dir"/WorldNiche/Models/{CountryRatings,JournalCountry}.swift \
  "$project_dir"/WorldNiche/Models/{TravelReplay,ReplayTripFinder,ReplayWorld,FirstReplay}.swift \
  "$project_dir/Tests/ReplayChecks.swift" -o "$check_dir/replay-checks"
TMPDIR="$check_dir/" "$check_dir/replay-checks"
