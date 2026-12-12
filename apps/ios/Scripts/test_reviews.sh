#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-reviews.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cd "$project_dir"
swiftc -swift-version 6 \
  WorldNiche/Models/{Country,CountryReadingProgress,DiscoveryJournal,DailyQuiz,ReviewModels,Social/SocialModels}.swift \
  WorldNiche/Services/Social/{SocialAPI,SocialAPI+Reviews,SocialAPI+Postcards}.swift \
  Tests/ReviewChecks.swift -o "$check_dir/review-checks"
TMPDIR="$check_dir/" "$check_dir/review-checks"
