#!/bin/sh
# Builds, checks and publishes a GitHub release (tag v<version>) for the
# version in Support/Info.plist, with the notes of its CHANGELOG.md section.
# Run by .github/workflows/release.yml when main gets a new version: a
# release is just a merged pull request that bumps both.
#
#   scripts/release.sh            publish (needs the Blablabla Release key)
#   scripts/release.sh --dry-run  everything but the signature and publishing
#
# Assets, with fixed names so releases/latest/download/<name> always works
# (scripts/install.sh): Blablabla.zip and SHA256SUMS.
set -eu
cd "$(dirname "$0")/.."
dry_run=false
[ "${1:-}" = --dry-run ] && dry_run=true

die() { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Support/Info.plist)
mkdir -p build
if ! scripts/release-notes.sh "$version" > build/notes.md; then
  $dry_run || exit 1
  echo "(essai : pas encore de notes pour $version)"
fi

if ! $dry_run; then
  if git ls-remote --exit-code -q --tags origin "refs/tags/v$version" >/dev/null; then
    echo "v$version est déjà publiée : rien à faire."
    exit 0
  fi
  [ -z "$(git status --porcelain)" ] || die "copie de travail non propre"
fi

scripts/test.sh
if $dry_run; then
  ./bundle.sh
else
  BLABLABLA_SIGN_IDENTITY="Blablabla Release" BLABLABLA_REQUIRE_SIGNATURE=1 ./bundle.sh
  codesign --verify --strict \
    -R='identifier "fr.levups.blablabla.swift" and certificate root = H"cd36789a12fa512dcaf26c5310ec894b5e1366c6"' \
    build/Blablabla.app || die "l'app n'est pas signée avec la clé Blablabla Release"
fi

out=build/release
rm -rf "$out"
mkdir -p "$out"
ditto -c -k --keepParent build/Blablabla.app "$out/Blablabla.zip"
(cd "$out" && shasum -a 256 Blablabla.zip > SHA256SUMS)

if $dry_run; then
  echo "Blablabla $version prête (essai) : $out"
  exit 0
fi
gh release create "v$version" "$out/Blablabla.zip" "$out/SHA256SUMS" \
  --target "${GITHUB_SHA:-$(git rev-parse HEAD)}" --title "Blablabla $version" --notes-file build/notes.md
