#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-social-checks.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries,daily-quiz,where-next-discovery}.json "$check_dir/"
swiftc -swift-version 6 \
  ${WORLDNICHE_LOCAL_FIXTURES:+"$project_dir/Tests/LocalFixtureStorage.swift"} \
  "$project_dir/WorldNiche/Models/TravelVisit.swift" \
  "$project_dir/WorldNiche/Models/TravelSuggestions.swift" \
  "$project_dir/WorldNiche/Models/CountryRatings.swift" \
  "$project_dir/WorldNiche/Models/JournalCountry.swift" \
  "$project_dir/WorldNiche/Models/TravelPhotoStore.swift" \
  "$project_dir/WorldNiche/Models/TravelStore.swift" \
  "$project_dir/WorldNiche/Models/TravelStyleCatalog.swift" \
  "$project_dir/WorldNiche/Services/Social/WhereNext.swift" \
  "$project_dir/WorldNiche/Services/Social/TravelPhotoTransport.swift" \
  "$project_dir/WorldNiche/Services/Social/TravelTransport.swift" \
  "$project_dir/WorldNiche/Models/AnalyticsEvent.swift" \
  "$project_dir/WorldNiche/Services/Telemetry.swift" \
  "$project_dir/WorldNiche/Models/DailyQuiz.swift" \
  "$project_dir/WorldNiche/Models/Country.swift" \
  "$project_dir/WorldNiche/Models/CountryReadingProgress.swift" \
  "$project_dir/WorldNiche/Models/DiscoveryJournal.swift" \
  "$project_dir/WorldNiche/Models/IntroProgress.swift" \
  "$project_dir/WorldNiche/Models/GuestImport.swift" \
  "$project_dir"/WorldNiche/Models/{PassportSummary,PhotoCalendar,PhotoCountryScan,PhotoVisitReview,TravelReplay,ReplayTripFinder,FirstReplay}.swift \
  "$project_dir/WorldNiche/Models/Social/SocialModels.swift" \
  "$project_dir/WorldNiche/Services/Social/SocialAPI.swift" \
  "$project_dir/WorldNiche/Services/Social/SocialAPI+Passports.swift" \
  "$project_dir/WorldNiche/Services/Social/SocialAPI+Ratings.swift" \
  "$project_dir/WorldNiche/Services/Social/AvatarPhotoFiles.swift" \
  "$project_dir/WorldNiche/Services/Social/ProfilePhotoCache.swift" \
  "$project_dir/WorldNiche/Services/Social/SocialStore.swift" \
  "$project_dir/Tests/SocialChecks.swift" -o "$check_dir/social-checks"
TMPDIR="$check_dir/" "$check_dir/social-checks" "$@"
