#!/usr/bin/env bash
# pack-functions.sh: write a tar of what deploy-functions.sh expects to stdout.
# Every folder with an index.ts, and _shared, without tests. Imports name their full
# package and version, so deno.json, which only the checks need, stays behind.
set -euo pipefail
cd "$(dirname "$0")/../functions"

folders=(_shared)
for entry in */index.ts; do folders+=("${entry%/index.ts}"); done
COPYFILE_DISABLE=1 tar --exclude='*_test.ts' --exclude='fixtures' --exclude='testing.ts' -cf - "${folders[@]}"
