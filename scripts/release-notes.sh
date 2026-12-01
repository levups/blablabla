#!/bin/sh
# Prints the "## <version>" section of CHANGELOG.md, without its heading.
#   scripts/release-notes.sh 1.0.0
set -eu
cd "$(dirname "$0")/.."
notes=$(awk -v version="$1" '
  /^## / { if (found) exit; if ($2 == version) { found = 1; next } }
  found
' CHANGELOG.md)
[ -n "$(printf '%s' "$notes" | tr -d '[:space:]')" ] || { echo "Pas de section « ## $1 » dans CHANGELOG.md" >&2; exit 1; }
printf '%s\n' "$notes"
