#!/usr/bin/env bash
# migrate-push.sh: push only the migrations a database has not had yet.
#
#   scripts/migrate-push.sh postgresql://user:pass@host:5432/postgres
#   scripts/migrate-push.sh SUPABASE_DB_URL      # the name of a variable that holds the URL
#
# Lists what is pending (apply-migrations.sh --dry-run), then applies it. Stops without
# applying anything if an applied file has changed. The URL is never printed.
set -euo pipefail

if [ $# -ne 1 ] || [ -z "$1" ]; then
    echo "Usage: $0 <database-url | name of a variable holding it>" >&2
    exit 2
fi

case "$1" in
    postgres://*|postgresql://*)
        url="$1"
        ;;
    *)
        case "$1" in
            [!A-Za-z_]*|*[!A-Za-z0-9_]*)
                echo "$1 is neither a postgres:// URL nor a variable name." >&2
                exit 2
                ;;
        esac
        url="${!1:-}"
        if [ -z "$url" ]; then
            echo "The variable $1 is empty or not set." >&2
            exit 2
        fi
        ;;
esac

runner="$(cd "$(dirname "$0")" && pwd)/apply-migrations.sh"
export DATABASE_URL="$url"

# Host and database only: the user and password stay out of the log.
target="$(printf '%s' "$url" | sed -E 's#^[a-z]+://([^@/]*@)?([^/?]*)(/[^?]*)?.*#\2\3#')"
echo "Target: $target"
echo ""

plan="$("$runner" --dry-run)"
echo "$plan"
case "$plan" in
    "Up to date"*) exit 0 ;;
esac
echo ""
"$runner"
