#!/bin/sh
# Creates and destroys an isolated local cluster. Does not accept a remote URL.
set -eu
project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
pg_bin=${WORLDNICHE_PG_BIN:-}
if [ -z "$pg_bin" ] && command -v pg_config >/dev/null 2>&1; then
  pg_bin=$(pg_config --bindir)
fi
for command in initdb pg_ctl psql; do
  test -x "$pg_bin/$command" || { echo "Set WORLDNICHE_PG_BIN to an installed PostgreSQL bin directory." >&2; exit 1; }
done
scratch=$(mktemp -d /tmp/worldniche-db-tests.XXXXXX)
finish() {
  "$pg_bin/pg_ctl" -D "$scratch/data" stop -m fast >/dev/null 2>&1 || true
  rm -rf "$scratch"
}
trap finish EXIT HUP INT TERM
"$pg_bin/initdb" -D "$scratch/data" --locale=C --encoding=UTF8 --auth=trust -U wn_test >"$scratch/init.log"
"$pg_bin/pg_ctl" -D "$scratch/data" -l "$scratch/server.log" -o "-k $scratch -h '' -p 55433" start >/dev/null
# Exercise a complete migration history without fixtures from earlier suites.
# The local integration driver receives only this cluster's psql and socket.
if [ "${1:-}" = --isolated ]; then
  shift
  for source in "$project_root/tests/bootstrap.sql" "$project_root/tests/storage_bootstrap.sql" "$project_root"/supabase/migrations/*.sql; do
    "$pg_bin/psql" -X -h "$scratch" -p 55433 -U wn_test -d postgres -v ON_ERROR_STOP=1 -q -f "$source"
  done
  "$@" "$pg_bin/psql" "$scratch"
  exit
fi
"$pg_bin/psql" -h "$scratch" -p 55433 -U wn_test -d postgres -v ON_ERROR_STOP=1 -q \
  -f "$project_root/tests/bootstrap.sql" \
  -f "$project_root/tests/storage_bootstrap.sql" \
  -f "$project_root/supabase/migrations/202610170001_social.sql" \
  -f "$project_root/supabase/migrations/202610180003_profile_photos.sql" \
  -f "$project_root/tests/social_security.sql" \
  -f "$project_root/tests/avatar_security.sql" \
  -f "$project_root/supabase/migrations/202610180004_profile_moderation.sql" \
  -f "$project_root/tests/moderation_security.sql" \
  -f "$project_root/supabase/migrations/202610240005_automatic_profile_checks.sql" \
  -f "$project_root/supabase/migrations/202610240006_profile_check_disclosure.sql" \
  -f "$project_root/tests/automatic_moderation.sql" \
  -f "$project_root/tests/sharing_preferences.sql"
PGUSER=wn_test python3 "$project_root/tests/automatic_check_race.py" --psql "$pg_bin/psql" --socket "$scratch"
PGUSER=wn_test python3 "$project_root/tests/consent_race.py" --psql "$pg_bin/psql" --socket "$scratch"
PGUSER=wn_test python3 "$project_root/tests/invitation_race.py" --psql "$pg_bin/psql" --socket "$scratch"
"$pg_bin/psql" -h "$scratch" -p 55433 -U wn_test -d postgres -v ON_ERROR_STOP=1 -q \
  -f "$project_root/supabase/migrations/202610270007_moderation_abuse_limits.sql"
PGUSER=wn_test python3 "$project_root/tests/moderation_abuse.py" --psql "$pg_bin/psql" --socket "$scratch"
PGUSER=wn_test python3 "$project_root/tests/automatic_check_race.py" --psql "$pg_bin/psql" --socket "$scratch"
"$pg_bin/psql" -h "$scratch" -p 55433 -U wn_test -d postgres -v ON_ERROR_STOP=1 -q \
  -f "$project_root/supabase/migrations/202610290008_private_journal.sql" \
  -f "$project_root/tests/journal_security.sql"
"$pg_bin/psql" -h "$scratch" -p 55433 -U wn_test -d postgres -v ON_ERROR_STOP=1 -q \
  -f "$project_root/supabase/migrations/202611010009_invitation_link_metadata.sql" \
  -f "$project_root/tests/invitation_link_metadata.sql"

"$pg_bin/psql" -h "$scratch" -p 55433 -U wn_test -d postgres -v ON_ERROR_STOP=1 -q \
  -f "$project_root/supabase/migrations/20261125011359_daily_country_quiz.sql" \
  -f "$project_root/supabase/migrations/20261125011621_quiz_reminders.sql" \
  -f "$project_root/tests/daily_quiz.sql"
"$pg_bin/psql" -h "$scratch" -p 55433 -U wn_test -d postgres -Atc \
  'select jsonb_agg(to_jsonb(q) order by day) from wn_private.quiz_schedule q' \
  | python3 "$project_root/tests/quiz_catalog.py"

"$pg_bin/psql" -h "$scratch" -p 55433 -U wn_test -d postgres -v ON_ERROR_STOP=1 -q \
  -f "$project_root/supabase/migrations/20261211000100_travel_visits.sql" \
  -f "$project_root/tests/travel_visits.sql" \
  -f "$project_root/supabase/migrations/20261211000200_travel_reviews.sql" \
  -f "$project_root/tests/travel_reviews.sql" \
  -f "$project_root/tests/retention.sql" \
  -f "$project_root/supabase/migrations/20261211000300_travel_photos.sql" \
  -f "$project_root/tests/travel_photos.sql" \
  -f "$project_root/supabase/migrations/20261211000400_friend_postcards.sql" \
  -f "$project_root/tests/friend_postcards.sql" \
  -f "$project_root/supabase/migrations/20261212000100_private_account.sql" \
  -f "$project_root/tests/private_account.sql" \
  -f "$project_root/supabase/migrations/20261212000200_friend_passports.sql" \
  -f "$project_root/tests/friend_passports.sql"
"$pg_bin/psql" -X -h "$scratch" -p 55433 -U wn_test -d postgres -v ON_ERROR_STOP=1 -q \
  -f "$project_root/supabase/migrations/20261212043000_where_next.sql" \
  -f "$project_root/supabase/migrations/20261213000100_passport_links.sql" \
  -f "$project_root/supabase/migrations/20261213173042_connected_passports.sql" \
  -f "$project_root/tests/friend_passports.sql" \
  -f "$project_root/tests/connected_passports.sql" \
  -f "$project_root/supabase/migrations/20261214032533_where_next_spend_guards.sql" \
  -f "$project_root/supabase/migrations/20261217204600_profile_stamps.sql" \
  -f "$project_root/tests/profile_stamps.sql" \
  -f "$project_root/supabase/migrations/20261223230000_country_stars.sql" \
  -f "$project_root/tests/country_stars.sql"
PGUSER=wn_test python3 "$project_root/tests/travel_visit_race.py" --psql "$pg_bin/psql" --socket "$scratch"
node "$project_root/tests/where_next_database.mjs" "$pg_bin/psql" "$scratch"
PGUSER=wn_test python3 "$project_root/tests/invitation_race.py" --psql "$pg_bin/psql" --socket "$scratch" --connected
