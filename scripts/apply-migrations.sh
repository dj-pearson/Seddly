#!/usr/bin/env bash
# apply-migrations.sh: migration runner with an applied-file ledger.
#
# Applies supabase/migrations/*.sql in name order, each file in its own transaction
# together with its ledger row, and only the files the ledger does not list yet.
# Lociate uses the same runner, ledger table and modes, so the apps behave alike.
#
# Usage:
#   scripts/apply-migrations.sh                       apply pending migrations
#   scripts/apply-migrations.sh --dry-run             list pending migrations, change nothing
#   scripts/apply-migrations.sh --status              show the ledger and what is pending
#   scripts/apply-migrations.sh --baseline            record every file as applied WITHOUT running it
#                                                     (for a database migrated before this runner)
#   scripts/apply-migrations.sh --verify-idempotent   run every applied file again, each in a
#                                                     transaction that is rolled back, and fail if
#                                                     one errors or changes the schema or data
#
# Connection: DATABASE_URL, else the PG* variables (PGHOST, PGPORT, PGUSER, PGPASSWORD,
# PGDATABASE). On hosted Supabase use the direct connection or the session pooler
# (port 5432), not the transaction pooler (6543): the runner holds a session lock.
#
# Rules it enforces:
#   * a failure rolls back that file and its ledger row, and nothing after it runs;
#   * a file whose checksum differs from the one recorded stops the run before anything is applied;
#   * pg_advisory_lock lets one run at a time touch the database; a second one waits, then
#     skips what the first applied.
#
# MIGRATIONS_DIR overrides the directory. Exit codes: 0 done, 1 failed, 2 usage.

set -euo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MIGRATIONS_DIR="${MIGRATIONS_DIR:-$REPO_ROOT/supabase/migrations}"
LEDGER="public.schema_migrations"
# Any constant works; it only has to be the same for every run against one database.
LOCK_KEY="hashtextextended('schema_migrations', 0)"

usage() { echo "Usage: $0 [--dry-run|--status|--baseline|--verify-idempotent]" >&2; exit 2; }

MODE="apply"
case "${1:-}" in
    "")                  MODE="apply" ;;
    --dry-run)           MODE="dry-run" ;;
    --status)            MODE="status" ;;
    --baseline)          MODE="baseline" ;;
    --verify-idempotent) MODE="verify" ;;
    -h|--help)           sed -n '2,29p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)                   echo "Unknown flag: $1" >&2; usage ;;
esac
[ $# -le 1 ] || usage

command -v psql >/dev/null 2>&1 || { echo "psql is not installed." >&2; exit 1; }

PSQL=(psql --no-psqlrc --quiet -v ON_ERROR_STOP=1)
if [ -n "${DATABASE_URL:-}" ]; then
    PSQL+=("$DATABASE_URL")
fi

q() { "${PSQL[@]}" -tAc "$1"; }

checksum() {
    # sha256sum on Linux, shasum on macOS: operators run this from both.
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

work="$(mktemp -d "${TMPDIR:-/tmp}/apply-migrations.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# ---------------------------------------------------------------------------
# Files
# ---------------------------------------------------------------------------
shopt -s nullglob
migrations=("$MIGRATIONS_DIR"/[0-9]*.sql)
shopt -u nullglob
if [ ${#migrations[@]} -eq 0 ]; then
    echo "No migrations found in $MIGRATIONS_DIR" >&2
    exit 1
fi

for migration in "${migrations[@]}"; do
    name="$(basename "$migration")"
    # Names go into SQL and psql commands, so allow only plain ones.
    case "$name" in
        *[!A-Za-z0-9_.-]*) echo "Refusing $name: use only letters, digits, '_', '-' and '.'." >&2; exit 1 ;;
    esac
    # The runner owns the transaction. A file that commits on its own would leave its
    # ledger row behind, or record work that a later failure in the file undid.
    # (PL/pgSQL's BEGIN takes no semicolon, so function bodies do not match.)
    if grep -qiE '^[[:space:]]*(BEGIN|COMMIT|ROLLBACK|START[[:space:]]+TRANSACTION)([[:space:]]+(TRANSACTION|WORK))?[[:space:]]*;' "$migration"; then
        echo "Refusing $name: it controls its own transaction (BEGIN, COMMIT or ROLLBACK)." >&2
        echo "Remove those lines; the runner wraps every file in one transaction." >&2
        exit 1
    fi
done

# ---------------------------------------------------------------------------
# Ledger
# ---------------------------------------------------------------------------
ensure_ledger() {
    q "SET client_min_messages = warning;
CREATE TABLE IF NOT EXISTS $LEDGER (
    filename    TEXT PRIMARY KEY,
    checksum    TEXT NOT NULL,
    applied_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    applied_by  TEXT NOT NULL DEFAULT current_user
);
COMMENT ON TABLE $LEDGER IS 'Applied migration ledger, maintained by scripts/apply-migrations.sh.';
ALTER TABLE $LEDGER ENABLE ROW LEVEL SECURITY;
-- Supabase exposes public through its API; its default privileges may grant new tables to these roles.
DO \$\$
DECLARE r TEXT;
BEGIN
    FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('REVOKE ALL ON $LEDGER FROM %I', r);
        END IF;
    END LOOP;
END;
\$\$;
" >/dev/null
}

ledger_exists() { [ "$(q "SELECT to_regclass('$LEDGER') IS NOT NULL")" = "t" ]; }

# Read-only modes leave a database without a ledger untouched.
if [ "$MODE" = "apply" ] || [ "$MODE" = "baseline" ]; then
    ensure_ledger
fi

: > "$work/ledger"
if ledger_exists; then
    q "SELECT filename || ' ' || checksum FROM $LEDGER ORDER BY filename" > "$work/ledger"
fi

recorded_sum() { awk -v f="$1" '$1 == f { print $2 }' "$work/ledger"; }

# ---------------------------------------------------------------------------
# Plan
# ---------------------------------------------------------------------------
pending=()
applied=()
drifted=()
for migration in "${migrations[@]}"; do
    name="$(basename "$migration")"
    recorded="$(recorded_sum "$name")"
    if [ -z "$recorded" ]; then
        pending+=("$migration")
    elif [ "$recorded" != "$(checksum "$migration")" ]; then
        drifted+=("$name")
    else
        applied+=("$migration")
    fi
done

# Ledger rows without a file: applied somewhere, then deleted or renamed in the repository.
orphans="$(awk '{ print $1 }' "$work/ledger" | while read -r f; do
    [ -f "$MIGRATIONS_DIR/$f" ] || echo "$f"
done)"

if [ "$MODE" = "status" ]; then
    if ledger_exists; then
        echo "Applied migrations ($LEDGER):"
        "${PSQL[@]}" -c "SELECT filename, applied_at, applied_by, left(checksum, 12) AS checksum
                         FROM $LEDGER ORDER BY filename;"
    else
        echo "No ledger yet: nothing has been applied by this runner."
    fi
    echo "Files: ${#migrations[@]}  applied: ${#applied[@]}  pending: ${#pending[@]}  changed since applied: ${#drifted[@]}"
    if [ ${#pending[@]} -gt 0 ]; then
        for migration in "${pending[@]}"; do echo "  pending  $(basename "$migration")"; done
    fi
    if [ ${#drifted[@]} -gt 0 ]; then
        for name in "${drifted[@]}"; do echo "  CHANGED  $name"; done
    fi
    if [ -n "$orphans" ]; then
        echo "$orphans" | sed 's/^/  no file  /'
    fi
    exit 0
fi

# A changed file that was already applied means the database and the repository
# disagree about the schema. Continuing would apply later migrations on top of an
# unknown state, so stop and make a human decide.
if [ ${#drifted[@]} -ne 0 ]; then
    echo "ERROR: these migrations were already applied but their contents have changed:" >&2
    for name in "${drifted[@]}"; do echo "  - $name" >&2; done
    echo "" >&2
    echo "Never edit an applied migration. Add a new one that makes the change forward." >&2
    echo "If the edit was cosmetic and the schema is genuinely unchanged, update the ledger deliberately:" >&2
    echo "  UPDATE $LEDGER SET checksum = '<new>' WHERE filename = '<name>';" >&2
    exit 1
fi

if [ -n "$orphans" ]; then
    echo "Note: the ledger lists files that are not in $MIGRATIONS_DIR:" >&2
    echo "$orphans" | sed 's/^/  - /' >&2
fi

# ---------------------------------------------------------------------------
# Verify idempotence
# ---------------------------------------------------------------------------
# Everything a migration can change, by definition rather than by oid, so that dropping
# and recreating an identical policy counts as no change. Data is compared per table.
fingerprint_sql() {
    cat <<'SQL'
CREATE FUNCTION pg_temp.schema_fingerprint() RETURNS TABLE (kind TEXT, name TEXT, def TEXT)
LANGUAGE plpgsql AS $fp$
DECLARE
    t REGCLASS;
    h TEXT;
BEGIN
    RETURN QUERY
    WITH ns AS (
        SELECT oid, nspname FROM pg_namespace
        WHERE nspname NOT IN ('pg_catalog', 'information_schema', 'pg_toast')
          AND nspname !~ '^pg_(temp|toast_temp)_'
    )
    SELECT 'schema', n.nspname::text, coalesce(n2.nspacl::text, '') FROM ns n JOIN pg_namespace n2 ON n2.oid = n.oid
    UNION ALL
    SELECT 'relation', c.oid::regclass::text,
           concat_ws(' ', c.relkind, c.relrowsecurity, c.relforcerowsecurity, c.relacl::text,
                     CASE WHEN c.relkind IN ('v', 'm') THEN pg_get_viewdef(c.oid) END)
    FROM pg_class c JOIN ns ON ns.oid = c.relnamespace
    WHERE c.relkind IN ('r', 'p', 'v', 'm', 'S', 'f')
    UNION ALL
    SELECT 'column', a.attrelid::regclass::text || '.' || a.attname,
           concat_ws(' ', a.attnum, format_type(a.atttypid, a.atttypmod), a.attnotnull,
                     pg_get_expr(d.adbin, d.adrelid), a.attidentity, a.attgenerated, a.attacl::text)
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid JOIN ns ON ns.oid = c.relnamespace
    LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
    WHERE a.attnum > 0 AND NOT a.attisdropped AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
    UNION ALL
    SELECT 'constraint', coalesce(co.conrelid::regclass::text, co.contypid::regtype::text) || '.' || co.conname,
           pg_get_constraintdef(co.oid)
    FROM pg_constraint co JOIN ns ON ns.oid = co.connamespace
    UNION ALL
    SELECT 'index', i.indexrelid::regclass::text, pg_get_indexdef(i.indexrelid)
    FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid JOIN ns ON ns.oid = c.relnamespace
    UNION ALL
    SELECT 'policy', p.schemaname || '.' || p.tablename || '.' || p.policyname,
           concat_ws(' ', p.permissive, p.roles::text, p.cmd, p.qual, p.with_check)
    FROM pg_policies p
    UNION ALL
    SELECT 'trigger', tg.tgrelid::regclass::text || '.' || tg.tgname,
           pg_get_triggerdef(tg.oid) || ' ' || tg.tgenabled::text
    FROM pg_trigger tg JOIN pg_class c ON c.oid = tg.tgrelid JOIN ns ON ns.oid = c.relnamespace
    WHERE NOT tg.tgisinternal
    UNION ALL
    SELECT 'function', p.oid::regprocedure::text,
           concat_ws(' ', pg_get_functiondef(p.oid), p.proacl::text, pg_get_userbyid(p.proowner))
    FROM pg_proc p JOIN ns ON ns.oid = p.pronamespace
    WHERE p.prokind IN ('f', 'p')
    UNION ALL
    SELECT 'type', ty.oid::regtype::text,
           concat_ws(' ', ty.typtype, ty.typacl::text,
                     (SELECT string_agg(e.enumlabel, ',' ORDER BY e.enumsortorder) FROM pg_enum e WHERE e.enumtypid = ty.oid))
    FROM pg_type ty JOIN ns ON ns.oid = ty.typnamespace
    WHERE ty.typtype IN ('e', 'd')
       OR (ty.typtype = 'c' AND (SELECT relkind FROM pg_class WHERE oid = ty.typrelid) = 'c')
    UNION ALL
    SELECT 'extension', e.extname::text, e.extversion FROM pg_extension e
    UNION ALL
    SELECT 'default acl', coalesce(da.defaclnamespace::regnamespace::text, '*') || '.' || da.defaclobjtype::text
           || '.' || pg_get_userbyid(da.defaclrole), da.defaclacl::text
    FROM pg_default_acl da;

    -- Rows of the tables migrations write to. Not the ledger, which this mode never writes.
    FOR t IN
        SELECT c.oid::regclass FROM pg_class c
        WHERE c.relnamespace IN ('public'::regnamespace) AND c.relkind IN ('r', 'p')
          AND c.oid <> to_regclass('public.schema_migrations')
        ORDER BY 1
    LOOP
        EXECUTE format('SELECT count(*) || '':'' || coalesce(md5(string_agg(x::text, E''\n'' ORDER BY x::text)), '''') FROM %s x', t)
            INTO h;
        kind := 'rows'; name := t::text; def := h;
        RETURN NEXT;
    END LOOP;
END;
$fp$;
SQL
}

if [ "$MODE" = "verify" ]; then
    if [ ${#pending[@]} -ne 0 ]; then
        echo "ERROR: ${#pending[@]} migration(s) are not applied yet. Apply them first:" >&2
        for migration in "${pending[@]}"; do echo "  $(basename "$migration")" >&2; done
        exit 1
    fi
    echo "Re-running ${#applied[@]} applied migration(s), each rolled back afterwards:"
    failed=()
    for migration in "${applied[@]}"; do
        name="$(basename "$migration")"
        script="$work/verify.sql"
        {
            fingerprint_sql
            echo "BEGIN;"
            echo "CREATE TEMP TABLE fp_before ON COMMIT DROP AS SELECT * FROM pg_temp.schema_fingerprint();"
            printf "\\\\i '%s'\n" "$migration"
            cat <<'SQL'
CREATE TEMP TABLE fp_after ON COMMIT DROP AS SELECT * FROM pg_temp.schema_fingerprint();
DO $chk$
DECLARE
    d TEXT;
BEGIN
    -- '-' was there before and is gone or different now, '+' is new or different.
    SELECT string_agg(format('  %s %s %s', sign, kind, name), E'\n' ORDER BY kind, name, sign) INTO d FROM (
        SELECT '-' AS sign, * FROM (SELECT * FROM fp_before EXCEPT SELECT * FROM fp_after) gone
        UNION ALL
        SELECT '+', * FROM (SELECT * FROM fp_after EXCEPT SELECT * FROM fp_before) added
    ) x;
    IF d IS NOT NULL THEN
        RAISE EXCEPTION 'running the file again changed the database:%', E'\n' || d;
    END IF;
END;
$chk$;
ROLLBACK;
SQL
        } > "$script"
        printf '  %s ... ' "$name"
        if "${PSQL[@]}" -f "$script" >/dev/null 2>"$work/err"; then
            echo "ok"
        else
            echo "FAILED"
            grep -v -E ' NOTICE: |^(QUERY|CONTEXT): |^        ' "$work/err" | head -40 | sed 's/^/      /' >&2 || true
            failed+=("$name")
        fi
    done
    if [ ${#failed[@]} -ne 0 ]; then
        echo "" >&2
        echo "${#failed[@]} migration(s) are not idempotent: ${failed[*]}" >&2
        exit 1
    fi
    echo "All ${#applied[@]} migrations ran again without error or change. Nothing was kept."
    exit 0
fi

# ---------------------------------------------------------------------------
# Apply
# ---------------------------------------------------------------------------
if [ ${#pending[@]} -eq 0 ]; then
    echo "Up to date: ${#migrations[@]} migrations already applied."
    exit 0
fi

echo "Pending migrations (${#pending[@]}):"
for migration in "${pending[@]}"; do echo "  $(basename "$migration")"; done

if [ "$MODE" = "dry-run" ]; then
    echo ""
    echo "(dry run: nothing applied)"
    exit 0
fi

if [ "$MODE" = "baseline" ]; then
    echo ""
    echo "Baselining: recording these as applied WITHOUT running them."
fi

# One session does everything, so that the advisory lock covers the whole run. Under
# the lock each file is checked against the ledger again: a run that waited for the
# lock skips what the run before it applied.
script="$work/apply.sql"
{
    echo "SET lock_timeout = '10min';"
    echo "SELECT pg_advisory_lock($LOCK_KEY);"
    echo "RESET lock_timeout;"
    for migration in "${pending[@]}"; do
        name="$(basename "$migration")"
        sum="$(checksum "$migration")"
        cat <<SQL
SELECT EXISTS (SELECT 1 FROM $LEDGER WHERE filename = '$name') AS done,
       EXISTS (SELECT 1 FROM $LEDGER WHERE filename = '$name' AND checksum <> '$sum') AS drifted \gset
\if :drifted
DO \$\$ BEGIN RAISE EXCEPTION 'another run recorded $name with a different checksum'; END \$\$;
\elif :done
\echo skipped $name (applied by another run)
\else
SQL
        if [ "$MODE" = "baseline" ]; then
            echo "INSERT INTO $LEDGER (filename, checksum) VALUES ('$name', '$sum');"
            printf '\\echo baselined %s\n' "$name"
        else
            cat <<SQL
\echo applying $name
BEGIN;
\i '$migration'
-- Ends a last statement the file left without a semicolon, so it cannot run into the INSERT.
;
INSERT INTO $LEDGER (filename, checksum) VALUES ('$name', '$sum');
COMMIT;
\echo ok $name
SQL
        fi
        printf '%s\n' '\endif'
    done
    echo "SELECT pg_advisory_unlock($LOCK_KEY);"
    # PostgREST caches the schema; tell a running one to read it again.
    [ "$MODE" = "baseline" ] || echo "NOTIFY pgrst, 'reload schema';"
} > "$script"

echo ""
: > "$work/current"
: > "$work/done"
set +e
# Shows the runner's own progress lines; query output from the migrations is dropped.
"${PSQL[@]}" -tA -f "$script" 2>"$work/err" | while IFS= read -r line; do
    case "$line" in
        "applying "*) echo "${line#applying }" > "$work/current"; printf '%s ... ' "${line#applying }" ;;
        "ok "*)       : > "$work/current"; echo x >> "$work/done"; echo "ok" ;;
        "baselined "*) echo x >> "$work/done"; echo "  baselined ${line#baselined }" ;;
        "skipped "*)  echo "${line#skipped }" ;;
    esac
done
status=${PIPESTATUS[0]}
set -e

if [ "$status" -ne 0 ]; then
    current="$(cat "$work/current")"
    [ -z "$current" ] || echo "FAILED"
    echo "" >&2
    grep -v ' NOTICE: ' "$work/err" >&2 || true
    echo "" >&2
    if [ -n "$current" ]; then
        echo "Rolled back $current and its ledger row; nothing after it ran. Fix it and run again." >&2
    else
        echo "Stopped before applying anything further." >&2
    fi
    exit 1
fi

# Warnings are part of the result, for example a retention job that could not be scheduled.
grep ' WARNING: ' "$work/err" >&2 || true
done_count="$(wc -l < "$work/done" | tr -d ' ')"
echo ""
if [ "$MODE" = "baseline" ]; then
    echo "Recorded $done_count migration(s) without running them."
else
    echo "Applied $done_count migration(s)."
fi
