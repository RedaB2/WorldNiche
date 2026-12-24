#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-ratings.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cd "$project_dir"
swiftc -swift-version 6 \
  WorldNiche/Models/{Country,CountryReadingProgress,DiscoveryJournal,DailyQuiz,CountryRatings,Social/SocialModels}.swift \
  WorldNiche/Services/Social/{SocialAPI,SocialAPI+Ratings,SocialAPI+Postcards}.swift \
  Tests/RatingChecks.swift -o "$check_dir/rating-checks"
TMPDIR="$check_dir/" "$check_dir/rating-checks"
