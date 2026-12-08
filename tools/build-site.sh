#!/bin/bash
# Copies what the public site serves from web/ into a clean folder for Netlify.
#
#   tools/build-site.sh [out-dir]     (default: dist/site next to this repo's web/)
#
# Left out: review captures (_review), tests, the Apps Script sources (backend), the engine's
# fixture generators (engine/tools), and the web README. The site itself has no build step.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
src="$root/web"
out="${1:-$root/dist/site}"

rm -rf "$out"
mkdir -p "$out"
rsync -a \
	--exclude '_review/' --exclude 'tests/' --exclude 'backend/' --exclude 'engine/tools/' \
	--exclude 'README.md' --exclude '.DS_Store' --exclude '._*' \
	"$src/" "$out/"

"$root/tools/scan-public.sh" "$out"
echo "build-site: $(find "$out" -type f | wc -l | tr -d ' ') files, $(du -sh "$out" | cut -f1) in $out"
