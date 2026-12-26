#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-travel-checks.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries,photo-time-zones}.json "$check_dir/"
swiftc -swift-version 6 \
  ${WORLDNICHE_LOCAL_FIXTURES:+"$project_dir/Tests/LocalFixtureStorage.swift"} \
  "$project_dir/WorldNiche/Models/Country.swift" \
  "$project_dir"/WorldNiche/Models/{PhotoCalendar,PhotoCountryScan,PhotoVisitReview}.swift \
  "$project_dir"/WorldNiche/Models/{TravelVisit,CountryRatings,JournalCountry,JournalStrings}.swift \
  "$project_dir/WorldNiche/Models/TravelPhotoStore.swift" \
  "$project_dir/WorldNiche/Models/TravelStore.swift" \
  "$project_dir/WorldNiche/Models/PassportSummary.swift" \
  "$project_dir"/Tests/{TravelChecks,CountryStarsChecks}.swift -o "$check_dir/travel-checks"
TMPDIR="$check_dir/" "$check_dir/travel-checks" "$project_dir/Tests/Fixtures/travel-log-2.0.1.json"

swiftc -swift-version 6 \
  "$project_dir/WorldNiche/Models/Country.swift" \
  "$project_dir/WorldNiche/Models/PassportSnapshot.swift" \
  "$project_dir/Tests/PassportSnapshotChecks.swift" -o "$check_dir/passport-checks"
"$check_dir/passport-checks"
