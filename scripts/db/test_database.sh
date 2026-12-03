#!/usr/bin/env bash
# Applies all Supabase migrations to a fresh, disposable PostgreSQL database and runs the pgTAP tests.
# Requires PostgreSQL with PostGIS and pgTAP installed. Does not touch any Supabase project.
#
#   scripts/db/test_database.sh            # uses: sudo -u postgres psql
#   PSQL="psql -h localhost -U postgres" scripts/db/test_database.sh
#
# The database named by RHOVE_TEST_DB (default rhove_ci_test) is dropped and recreated.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
db="${RHOVE_TEST_DB:-rhove_ci_test}"
read -r -a psql <<< "${PSQL:-sudo -u postgres psql}"
run() { "${psql[@]}" -X -q -v ON_ERROR_STOP=1 "$@"; }

run -d postgres -c "drop database if exists \"$db\"" -c "create database \"$db\""

echo "== Supabase stand-ins"
run -d "$db" -f - < "$root/scripts/db/supabase_shim.sql"

for migration in "$root"/supabase/migrations/*.sql; do
  echo "== Migration $(basename "$migration")"
  run -d "$db" -f - < "$migration"
done

status=0
for test_file in "$root"/supabase/tests/database/*.sql; do
  echo "== Test $(basename "$test_file")"
  if ! output="$("${psql[@]}" -X -q -At -v ON_ERROR_STOP=1 -d "$db" -f - < "$test_file" 2>&1)"; then
    printf '%s\n' "$output"; echo "FAILED: psql error in $(basename "$test_file")"; status=1; continue
  fi
  # Print TAP lines only (set_config echoes are noise).
  printf '%s\n' "$output" | grep -E '^(ok|not ok|1\.\.[0-9]+|#)' || true
  if printf '%s\n' "$output" | grep -qE '^not ok|^# Looks like'; then
    echo "FAILED: $(basename "$test_file")"; status=1
  elif ! printf '%s\n' "$output" | grep -qE '^1\.\.[0-9]+'; then
    echo "FAILED: no TAP plan in $(basename "$test_file")"; status=1
  fi
done

[ "$status" -eq 0 ] && echo "All database tests passed." || echo "Database tests failed."
exit "$status"
