#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-suggestions.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
cp "$project_dir"/WorldNiche/Resources/{countries,historical-facts,where-next-discovery}.json "$check_dir/"
swiftc -swift-version 6 "$project_dir"/WorldNiche/Models/{Country,TravelVisit,TravelStyleCatalog,TravelSuggestions,CountryRatings}.swift \
    "$project_dir/Tests/SuggestionChecks.swift" -o "$check_dir/suggestion-checks"
"$check_dir/suggestion-checks"
