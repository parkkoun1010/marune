#!/bin/bash
# Rebuilds ios/ from a checkout of the Marune app and generates ios/Marune.xcodeproj.
#
#   tools/export-ios.sh <source-checkout> [patterns-file]
#
# The copy takes the checkout's working tree, uncommitted edits included, limited
# to the allow-list below and to files that git tracks or would track. ios/ is
# generated output: change the source checkout, then run this again. The new
# tree replaces ios/ only after tools/scan-public.sh passes on it, so a failed
# run leaves the previous ios/ in place. Requires XcodeGen (brew install xcodegen).
set -euo pipefail

src="${1:?usage: export-ios.sh <source-checkout> [patterns-file]}"
patterns="${2:-}"
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/ios"
stage="$root/.ios-export.tmp"
old="$root/.ios-export.old"

# What the app, its tests, and XcodeGen need. Everything else in the checkout stays
# private: agent instructions, docs, the separate MaruneValidation.xcodeproj, and the
# checked-in Marune.xcodeproj, which is generated again below.
allow=(project.yml Marune MaruneAppResources MaruneTests MaruneUITests MaruneValidationResources MaruneValidationUITests)

command -v xcodegen >/dev/null || { echo "export-ios: xcodegen not found (brew install xcodegen)" >&2; exit 2; }
[ -f "$src/project.yml" ] || { echo "export-ios: $src has no project.yml" >&2; exit 2; }
git -C "$src" rev-parse --is-inside-work-tree >/dev/null

# Leftovers of a run that stopped early. Neither is ever the published tree.
rm -rf "$stage" "$old"
mkdir -p "$stage"
list="$(mktemp -t export-ios)"
trap 'rm -rf "$stage" "$list"' EXIT

git -C "$src" ls-files -z --cached --others --exclude-standard -- "${allow[@]}" |
	while IFS= read -r -d '' f; do
		[ -f "$src/$f" ] || continue # tracked, but deleted in the working tree
		[ "$(basename "$f")" = .DS_Store ] && continue
		printf '%s\0' "$f"
	done > "$list"
# COPYFILE_DISABLE keeps macOS from adding ._ files for extended attributes.
COPYFILE_DISABLE=1 tar -C "$src" --null -T "$list" -cf - | tar -C "$stage" -xf -

cat > "$stage/.gitignore" << 'EOF'
.DS_Store
xcuserdata/
*.xcuserstate
DerivedData/
build/
EOF

(cd "$stage" && xcodegen generate --spec project.yml --quiet)

"$root/tools/scan-public.sh" "$stage" ${patterns:+"$patterns"}

[ -d "$out" ] && mv "$out" "$old"
mv "$stage" "$out"
rm -rf "$old"

dirty=""
[ -n "$(git -C "$src" status --porcelain -- "${allow[@]}")" ] && dirty=", with uncommitted changes"
echo "export-ios: $(find "$out" -type f | wc -l | tr -d ' ') files, $(du -sh "$out" | cut -f1) in ios/"
echo "export-ios: from $(git -C "$src" rev-parse --short HEAD)$dirty"
