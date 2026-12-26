#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-photo-checks.XXXXXX")"
trap 'rm -rf "$check_dir"' EXIT
swiftc -swift-version 6 "$project_dir"/WorldNiche/Models/{Country,TravelVisit,TravelPhotoStore}.swift \
    ${WORLDNICHE_LOCAL_FIXTURES:+"$project_dir/Tests/LocalFixtureStorage.swift"} \
    "$project_dir/Tests/PhotoChecks.swift" -o "$check_dir/photo-checks"
"$check_dir/photo-checks"
