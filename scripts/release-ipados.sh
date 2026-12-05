#!/bin/bash
# Make the Tetsu .ipa files for sideloading (TSK-703 of docs/distribution/README.md, contract CON-706).
#
# Usage: scripts/release-ipados.sh [options]
#   -c        clean: delete the build folder first (a full build from zero)
#   -h        help
#
# Default: an unsigned .ipa for AltStore and SideStore (they re-sign it with the user's Apple ID).
#   Build folder: build-release-ios (always unsigned: CHIAKI_IOS_TEAM is ignored here).
#   Output:       build-release-ios/Tetsu-<version>-unsigned.ipa
#
# Rules (CON-706):
#   - The script refuses a git tree with uncommitted changes to tracked files.
#   - The app gets TetsuSourceCommit (the commit hash) in its Info.plist, and COPYING and
#     LICENSES/ in the bundle (AGPL-3.0).
#   - No secret is stored in the repository.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
clean=0

while getopts "ch" opt; do
	case "$opt" in
		c) clean=1 ;;
		h) sed -n '2,17p' "$0"; exit 0 ;;
		*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))

die() { echo "error: $*" >&2; exit 1; }

(( $# == 0 )) || die "unexpected argument: $1 (see -h)"
for tool in git plutil ditto shasum; do
	command -v "$tool" >/dev/null || die "$tool not found"
done

# A release must match one commit: refuse uncommitted changes to tracked files. Untracked files
# (for example .venv, which the build makes) do not block, but the script lists them.
cd "$root"
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
	git status --short --untracked-files=no >&2
	die "the git tree has uncommitted changes: commit or stash them first"
fi
untracked="$(git status --porcelain --untracked-files=normal | grep '^??' | grep -v '^?? \.venv/$' || true)"
if [[ -n "$untracked" ]]; then
	echo "warning: untracked files (not in the commit; they must not be part of the build):" >&2
	echo "$untracked" >&2
fi
commit="$(git rev-parse HEAD)"

# Copy the app, add the commit hash and the licences, and zip Payload/Tetsu.app as an .ipa.
# $1 = the built app, $2 = the output folder, $3 = the .ipa file name.
make_ipa() {
	local app="$1" out="$2" name="$3"
	local stage="$out/ipa-stage"
	rm -rf "$stage" "${out:?}/$name"
	mkdir -p "$stage/Payload"
	ditto "$app" "$stage/Payload/Tetsu.app"
	add_notices "$stage/Payload/Tetsu.app"
	(cd "$stage" && ditto -c -k --sequesterRsrc --keepParent Payload "$out/$name")
	rm -rf "$stage"
}

# Write TetsuSourceCommit into the app's Info.plist; copy COPYING and LICENSES/ into the app.
add_notices() {
	local app="$1"
	plutil -replace TetsuSourceCommit -string "$commit" "$app/Info.plist"
	cp "$root/COPYING" "$app/COPYING"
	rm -rf "$app/LICENSES"
	ditto "$root/LICENSES" "$app/LICENSES"
}

print_result() {
	local ipa="$1"
	echo
	echo "==> $ipa"
	echo "    commit  $commit"
	echo "    SHA-256 $(shasum -a 256 "$ipa" | awk '{print $1}')"
}

build_dir="$root/build-release-ios"
build_opts=(-b "$build_dir")
(( clean )) && build_opts+=(-c)

echo "==> Building Tetsu for iPadOS, unsigned, in $build_dir (commit $commit)"
env -u CHIAKI_IOS_TEAM "$root/scripts/build-ipados.sh" "${build_opts[@]}"

app="$build_dir/macos/Release-iphoneos/Tetsu.app"
[[ -f "$app/Info.plist" ]] || die "$app was not built"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Info.plist")"
ipa="$build_dir/Tetsu-$version-unsigned.ipa"
make_ipa "$app" "$build_dir" "$(basename "$ipa")"
print_result "$ipa"
