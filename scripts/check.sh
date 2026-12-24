#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-all}" in
  private)
    python3 scripts/check_private_files.py
    python3 -m unittest discover -s scripts/tests -p 'test_*.py'
    ;;
  analytics)
    python3 -m unittest discover -s tools/analytics -p 'test_*.py'
    node --test tools/analytics/*.test.mjs
    ;;
  web)
    npm --prefix apps/web ci --ignore-scripts
    npm --prefix apps/web test
    npm --prefix apps/web run build
    npm --prefix apps/web run validate
    ;;
  backend)
    npm --prefix backend ci --ignore-scripts
    npm --prefix backend run test:edge
    npm --prefix backend run test:invites
    npm --prefix backend run test:database
    ;;
  swift)
    for suite in analytics globe intro replay journal avatars readings feeds social guest_import travel ratings suggestions photos photo_countries photo_scan trip_photos post_visits post_visit_queue reminder_offers; do
      bash "apps/ios/Scripts/test_${suite}.sh"
    done
    ;;
  assets) python3 scripts/check_assets.py ;;
  all)
    for suite in private analytics assets web backend swift; do bash scripts/check.sh "$suite"; done
    ;;
  *) echo "Usage: bash scripts/check.sh [private|analytics|assets|web|backend|swift|all]" >&2; exit 2 ;;
esac
