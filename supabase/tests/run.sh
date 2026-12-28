#!/usr/bin/env bash
# Runs the migrations and database tests, then the function integration tests.
# Needs psql, curl and deno.
#   supabase/tests/run.sh                    starts a throwaway Postgres
#   TEST_DATABASE_URL=... supabase/tests/run.sh   uses that server (creates and drops one database)
set -euo pipefail
cd "$(dirname "$0")/.."

cleanup=()
finish() { for step in "${cleanup[@]}"; do eval "$step" || true; done; }
trap finish EXIT

if [ -z "${TEST_DATABASE_URL:-}" ]; then
  bin="${PG_BIN:-/usr/lib/postgresql/16/bin}"
  [ -x "$bin/initdb" ] || { echo "No Postgres in $bin. Set PG_BIN or TEST_DATABASE_URL." >&2; exit 1; }
  dir="$(mktemp -d)"
  # initdb refuses to run as root.
  as=()
  if [ "$(id -u)" = 0 ]; then chown postgres "$dir"; as=(runuser -u postgres --); fi
  port="${PG_TEST_PORT:-54329}"
  cleanup+=("cd /; ${as[*]} $bin/pg_ctl -D $dir/data -m immediate stop >/dev/null; rm -rf $dir")
  (cd "$dir" && "${as[@]}" "$bin/initdb" -D "$dir/data" -U postgres -A trust >/dev/null)
  (cd "$dir" && "${as[@]}" "$bin/pg_ctl" -D "$dir/data" -l "$dir/log" -w \
    -o "-p $port -c listen_addresses=127.0.0.1 -k $dir" start >/dev/null)
  TEST_DATABASE_URL="postgres://postgres@127.0.0.1:$port/postgres"
fi

db="seddly_test_$$"
psql "$TEST_DATABASE_URL" -qc "CREATE DATABASE $db"
cleanup=("psql '$TEST_DATABASE_URL' -qc 'DROP DATABASE $db WITH (FORCE)'" "${cleanup[@]}")
url="${TEST_DATABASE_URL%/*}/$db"
run() { PGOPTIONS='-c client_min_messages=notice' psql "$url" -v ON_ERROR_STOP=1 -qAtX "$@"; }

run -f tests/database/00_auth_stub.sql
# As the deploy applies them: one transaction per file, with a ledger of what ran.
migrate() { DATABASE_URL="$url" ../scripts/apply-migrations.sh "$@"; }
migrate

echo "test migrations are idempotent"
again="$(migrate)"
case "$again" in
  "Up to date:"*) ;;
  *) echo "FAILED: a second run applied something: $again" >&2; exit 1 ;;
esac
echo "ok - a second run applies nothing"
# Each file again, rolled back, compared with the database before it.
migrate --verify-idempotent >/dev/null || { migrate --verify-idempotent; exit 1; }
echo "ok - every migration runs again without changing schema or data"
# And for real, so the tests below run on a database that had every file twice.
for f in migrations/*.sql; do
  PGOPTIONS='-c client_min_messages=error' psql "$url" -v ON_ERROR_STOP=1 -qAtX --single-transaction -f "$f" >/dev/null \
    || { echo "FAILED: re-running $(basename "$f") directly" >&2; exit 1; }
done
echo "ok - every migration runs again directly"

run -f tests/database/01_helpers.sql
for f in tests/database/*_test.sql; do
  echo "test $(basename "$f")"
  run -f "$f" 2>&1 >/dev/null | sed -e 's/^psql:[^ ]* NOTICE:  //'
done

# Eighty requests from ten connections against a limit of twenty-five.
echo "test rate limiter concurrency"
run -c "INSERT INTO auth.users (id) VALUES ('c0000000-0000-4000-8000-000000000009')"
script="$(mktemp)"; results="$(mktemp)"
cleanup+=("rm -f $script $results")
for _ in $(seq 8); do
  echo "SELECT allowed FROM public.consume_rate_limit('c0000000-0000-4000-8000-000000000009', 'race', 25, 600);" >> "$script"
done
pids=()
for _ in $(seq 10); do psql "$url" -v ON_ERROR_STOP=1 -qAtX -f "$script" >> "$results" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid"; done
allowed="$(grep -c '^t$' "$results")"; total="$(wc -l < "$results")"
[ "$allowed" = 25 ] && [ "$total" = 80 ] || { echo "FAILED: $allowed of $total allowed, want 25 of 80" >&2; exit 1; }
echo "ok - 25 of 80 concurrent requests allowed"

# A device pushes its stale copy while the purge is removing the row.
echo "test purge against a concurrent push"
stale="d0000000-0000-4000-8000-000000000001"
run <<SQL
ALTER TABLE public.entities DISABLE TRIGGER entities_stamp;
INSERT INTO public.entities (id, user_id, name, deleted_at)
VALUES ('$stale', 'c0000000-0000-4000-8000-000000000009', 'x', now() - INTERVAL '31 days');
ALTER TABLE public.entities ENABLE TRIGGER entities_stamp;
SQL
run -c "BEGIN" -c "SELECT public.hard_delete_expired_records()" -c "SELECT pg_sleep(1)" -c "COMMIT" >/dev/null 2>&1 & purge=$!
sleep 0.4
run -c "INSERT INTO public.entities (id, user_id, name) VALUES ('$stale', 'c0000000-0000-4000-8000-000000000009', 'x')
        ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name"
wait "$purge"
back="$(run -c "SELECT count(*) FROM public.entities WHERE id = '$stale'")"
[ "$back" = 0 ] || { echo "FAILED: a purged row came back" >&2; exit 1; }
echo "ok - a push during the purge does not restore the row"

echo "test functions through PostgREST"
run -f tests/database/90_signup_helper.sql
postgrest="${POSTGREST_BIN:-}"
if [ -z "$postgrest" ]; then
  version=16.8
  sha256=b71a3d14938c9539d04080d14ecfb21bf2ee010feb8f20261abd38eabcaf2fac
  tools="$(mktemp -d)"
  cleanup+=("rm -rf $tools")
  curl -fsSL --retry 3 -o "$tools/postgrest.tar.xz" \
    "https://github.com/PostgREST/postgrest/releases/download/v$version/postgrest-v$version-linux-static-x86-64.tar.xz"
  echo "$sha256  $tools/postgrest.tar.xz" | sha256sum --check --quiet
  tar -xf "$tools/postgrest.tar.xz" -C "$tools"
  postgrest="$tools/postgrest"
fi
export TEST_JWT_SECRET="a-secret-that-exists-only-in-this-test-run"
rest_port="${POSTGREST_TEST_PORT:-54330}"
export TEST_POSTGREST_URL="http://127.0.0.1:$rest_port"
log="$(mktemp)"
PGRST_DB_URI="$url" PGRST_DB_SCHEMAS=public PGRST_DB_ANON_ROLE=anon PGRST_JWT_SECRET="$TEST_JWT_SECRET" \
  PGRST_SERVER_HOST=127.0.0.1 PGRST_SERVER_PORT="$rest_port" PGRST_LOG_LEVEL=error "$postgrest" > "$log" 2>&1 &
rest_pid=$!
cleanup=("kill $rest_pid; wait $rest_pid 2>/dev/null; rm -f $log" "${cleanup[@]}")
# Any HTTP answer, 401 included, means it is up.
for _ in $(seq 100); do
  curl -s -o /dev/null "$TEST_POSTGREST_URL/" && break
  kill -0 "$rest_pid" 2>/dev/null || break
  sleep 0.1
done
curl -sS -o /dev/null "$TEST_POSTGREST_URL/" || { cat "$log" >&2; exit 1; }
deno test --config functions/deno.json --frozen --allow-env --allow-read --allow-net=127.0.0.1 tests/functions/

echo "all backend database tests passed"
