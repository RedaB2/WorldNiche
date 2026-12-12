#!/bin/bash
set -eu
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worldniche-reminder-offers.XXXXXX")"
trap 'if [[ -f "$check_dir/checks" ]]; then unlink "$check_dir/checks"; fi; rmdir "$check_dir"' EXIT
swiftc -swift-version 6 "$project_dir/WorldNiche/Models/ReminderOfferPolicy.swift" \
    "$project_dir/Tests/ReminderOfferChecks.swift" -o "$check_dir/checks"
"$check_dir/checks"
