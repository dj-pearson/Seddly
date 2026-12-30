#!/usr/bin/env bash
# Tests supabase/server/deploy-functions.sh against a throwaway stack folder and a fake docker.
set -euo pipefail
cd "$(dirname "$0")/../.."
script="$PWD/supabase/server/deploy-functions.sh"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
stack="$dir/stack"
live="$stack/volumes/functions"
mkdir -p "$dir/bin" "$live/main" "$live/delete-account" "$live/other-app"
echo router > "$live/main/index.ts"
echo old > "$live/delete-account/index.ts"
echo gone > "$live/delete-account/removed.ts"
echo other > "$live/other-app/index.ts"

cat > "$dir/bin/docker" <<'FAKE'
#!/usr/bin/env bash
echo "$*" | head -1 >> "$DOCKER_LOG"
if [ "$2" = exec ]; then printf '%b' "$DOCKER_REPLY"; fi
FAKE
chmod +x "$dir/bin/docker"
export PATH="$dir/bin:$PATH" DOCKER_LOG="$dir/log" PROBE_SECONDS=0
running='HTTP/1.1 401 Unauthorized\r\n\r\n{"error":"unauthorized"}'

deploy() { # expected exit code, expected text, reply; the archive is on stdin
  local code=0 output
  output="$(DOCKER_REPLY="$3" "$script" "$stack" 2>&1)" || code=$?
  if [ "$code" != "$1" ] || [[ "$output" != *"$2"* ]]; then
    echo "Expected exit $1 and \"$2\", got exit $code: $output" >&2
    exit 1
  fi
  if compgen -G "$live/.deploy.??????" >/dev/null; then echo "A work folder was left behind" >&2; exit 1; fi
}
is() { [ "$(cat "$live/$1")" = "$2" ] || { echo "$1 is not \"$2\"" >&2; exit 1; }; }
archive() { tar -C "$dir/$1" -cf - .; }

# Refused archives change nothing and restart nothing.
mkdir -p "$dir/router/main" "$dir/no-index/delete-account" "$dir/link/delete-account" "$dir/empty" "$dir/hidden/.env"
echo bad | tee "$dir/router/main/index.ts" "$dir/link/delete-account/index.ts" > "$dir/no-index/delete-account/handler.ts"
ln -s /etc/passwd "$dir/link/delete-account/link.ts"
archive router | deploy 1 "main belongs to the stack" "$running"
archive no-index | deploy 1 "has no index.ts" "$running"
archive link | deploy 1 "other than files and folders" "$running"
archive empty | deploy 1 "is empty" "$running"
archive hidden | deploy 1 "not a function name" "$running"
echo nonsense | deploy 1 "could not be read" "$running"
is main/index.ts router
is delete-account/index.ts old
[ ! -e "$DOCKER_LOG" ] || { echo "docker ran for a refused archive" >&2; exit 1; }

# The archive that the workflow sends.
supabase/server/pack-functions.sh | deploy 0 "The functions are running" "$running"
for source in supabase/functions/*/index.ts; do cmp "$source" "$live/${source#supabase/functions/}"; done
cmp supabase/functions/_shared/http.ts "$live/_shared/http.ts"
is main/index.ts router
is other-app/index.ts other
[ ! -e "$live/delete-account/removed.ts" ] || { echo "A removed file is still live" >&2; exit 1; }
[ -z "$(find "$live" -name '*_test.ts' -o -name fixtures -o -name 'deno.*')" ] || { echo "Test files were deployed" >&2; exit 1; }
grep -qx 'compose restart functions' "$DOCKER_LOG"

# Functions that do not start, or a router that wants its own token, fail the deploy.
supabase/server/pack-functions.sh | deploy 1 "does not answer" ""
supabase/server/pack-functions.sh | deploy 1 "FUNCTIONS_VERIFY_JWT=false" 'HTTP/1.1 401 Unauthorized\r\n\r\n{"msg":"Missing authorization header"}'

echo "deploy-functions.sh: all tests passed"
