#!/usr/bin/env bash
# deploy-functions.sh STACK_DIR: put the edge functions sent on stdin live.
#
# Runs on the server that hosts Supabase, as the only command the deploy key may run.
# SETUP.md section 2 installs it. deploy-supabase.yml sends a tar of supabase/functions.
#
# Replaces the folders in the archive and restarts the functions container. Everything
# else in volumes/functions stays, above all `main`, the stack's router.
set -euo pipefail
umask 022

fail() { echo "$*" >&2; exit 1; }

[ $# -eq 1 ] || fail "Usage: $0 <folder with the stack's docker-compose.yml>"
cd "$1" || fail "The stack folder does not exist."
live=volumes/functions
[ -f "$live/main/index.ts" ] || fail "There is no $live/main/index.ts here, so this is not a Supabase stack."

exec 9>"$live/.deploy.lock"
if command -v flock >/dev/null; then flock -n 9 || fail "Another deploy is running."; fi

# Next to the live folders, so that each swap below is a rename.
work="$(mktemp -d "$live/.deploy.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/new" "$work/old"
tar -xf - --no-same-owner -C "$work/new" || fail "The archive could not be read. Nothing was changed."

# Check all of it before touching anything live.
[ -z "$(find "$work/new" ! -type f ! -type d)" ] || fail "The archive holds something other than files and folders. Nothing was changed."
names=()
for path in "$work"/new/* "$work"/new/.[!.]*; do
  [ -e "$path" ] || continue
  name="${path##*/}"
  case "$name" in
    main | hello) fail "$name belongs to the stack. Nothing was changed." ;;
    _shared) ;;
    [!a-z]* | *[!a-z0-9-]*) fail "$name is not a function name. Nothing was changed." ;;
    *) [ -f "$path/index.ts" ] || fail "$name has no index.ts. Nothing was changed." ;;
  esac
  names+=("$name")
done
[ "${#names[@]}" -gt 0 ] || fail "The archive is empty. Nothing was changed."

for name in "${names[@]}"; do
  if [ -e "$live/$name" ]; then mv "$live/$name" "$work/old/$name"; fi
  mv "$work/new/$name" "$live/$name"
done
echo "Replaced: ${names[*]}"

# Restart, not `up`: it cannot recreate the container from a different set of compose files.
docker compose restart functions

# Without a token, a function that starts answers 401 with its own error body. The first
# start downloads the packages, so allow it two minutes.
# shellcheck disable=SC2016 # expanded by the shell in the container
probe='exec 3<>/dev/tcp/127.0.0.1/9000
printf "POST /extract-commitments HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}" >&3
timeout 30 cat <&3'
deadline=$((SECONDS + ${PROBE_SECONDS:-120}))
while :; do
  reply="$(docker compose exec -T functions bash -c "$probe" </dev/null 2>/dev/null || true)"
  case "$reply" in
    *'"error":"unauthorized"'*) echo "The functions are running."; exit 0 ;;
    "HTTP/1.1 401"*) fail "The new functions are in place, but the router refused a call without a token. Set FUNCTIONS_VERIFY_JWT=false in the stack's .env and recreate the functions container." ;;
  esac
  [ "$SECONDS" -lt "$deadline" ] || break
  sleep 3
done
fail "The new functions are in place, but extract-commitments does not answer. On the server, run: docker compose logs functions"
