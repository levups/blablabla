#!/bin/sh
# Installs or updates Blablabla from its GitHub releases, in /Applications.
#
#   curl -fsSL https://raw.githubusercontent.com/levups/blablabla/main/scripts/install.sh | sh
#
# A given version: BLABLABLA_VERSION=1.0.0 (default: the latest release).
# Running it again updates. The app is not notarized by Apple: a file
# fetched by curl carries no quarantine, so macOS opens it without the
# "unidentified developer" block a browser download would get. In exchange,
# this script checks the download (checksum) and who signed it (the
# Blablabla Release key) before it touches anything.
set -eu

REPO=levups/blablabla
VERSION=${BLABLABLA_VERSION:-latest}
APPS=${BLABLABLA_APPS:-/Applications}
# Only an app signed with the Blablabla Release key is installed. Tests
# override it to accept the ad hoc builds of pull requests.
REQUIREMENT=${BLABLABLA_REQUIREMENT:-'identifier "fr.levups.blablabla.swift" and certificate root = H"cd36789a12fa512dcaf26c5310ec894b5e1366c6"'}

say() { printf '\033[32m==>\033[0m %s\n' "$*"; }
die() { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || die "Blablabla est une app macOS."
[ "$(uname -m)" = arm64 ] || die "Blablabla demande un Mac Apple silicon."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 27 ] || die "Blablabla demande macOS 27 ou plus récent (ce Mac : $(sw_vers -productVersion))."
mkdir -p "$APPS" 2>/dev/null || true
[ -w "$APPS" ] || die "Impossible d'écrire dans $APPS : un compte administrateur est nécessaire."

if [ -n "${BLABLABLA_BASE_URL:-}" ]; then  # tests: a folder of assets (file://…)
  base=$BLABLABLA_BASE_URL
elif [ "$VERSION" = latest ]; then
  base="https://github.com/$REPO/releases/latest/download"
else
  base="https://github.com/$REPO/releases/download/v${VERSION#v}"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
say "Téléchargement de Blablabla ($VERSION)…"
for asset in Blablabla.zip SHA256SUMS; do
  curl -fsSL --retry 2 "$base/$asset" -o "$tmp/$asset" || die "Impossible de télécharger $asset depuis $base"
done
(cd "$tmp" && shasum -a 256 -c SHA256SUMS >/dev/null) || die "Somme de contrôle incorrecte : téléchargement abîmé."

ditto -x -k "$tmp/Blablabla.zip" "$tmp/app"
app="$tmp/app/Blablabla.app"
[ -d "$app" ] || die "Archive inattendue."
codesign --verify --strict -R="$REQUIREMENT" "$app" 2>/dev/null \
  || die "Signature inattendue : ce n'est pas une version officielle de Blablabla. Rien n'a été installé."

if pgrep -xq Blablabla; then
  say "Arrêt de la version en cours…"
  pkill -x Blablabla || true
  i=0
  while pgrep -xq Blablabla && [ $i -lt 20 ]; do sleep 0.5; i=$((i + 1)); done
fi

rm -rf "$APPS/Blablabla.app"
ditto "$app" "$APPS/Blablabla.app"
xattr -dr com.apple.quarantine "$APPS/Blablabla.app" 2>/dev/null || true

installed=$(defaults read "$APPS/Blablabla.app/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo "?")
say "Blablabla $installed installé dans $APPS."
[ -n "${BLABLABLA_NO_OPEN:-}" ] || open "$APPS/Blablabla.app"
