#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-import-checks.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir/WorldNiche/Resources/countries.json" "$check_dir/"
swiftc -swift-version 6 \
  ${WORLDNICHE_LOCAL_FIXTURES:+"$project_dir/Tests/LocalFixtureStorage.swift"} \
  "$project_dir"/WorldNiche/Models/{Country,CountryRatings,CountryReadingProgress,DailyQuiz,DiscoveryJournal,GuestImport,JournalCountry,TravelPhotoStore,TravelStore,TravelVisit}.swift \
  "$project_dir/WorldNiche/Models/Social/SocialModels.swift" \
  "$project_dir/WorldNiche/Services/Social/SocialAPI.swift" \
  "$project_dir/Tests/GuestImportChecks.swift" -o "$check_dir/import-checks"
TMPDIR="$check_dir/" "$check_dir/import-checks"
