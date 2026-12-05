#!/bin/bash
# Make the Tetsu .ipa files for sideloading (TSK-703 of docs/distribution/README.md, contract CON-706).
#
# Usage: scripts/release-ipados.sh [options]
#   -a        make the ad-hoc .ipa instead of the unsigned one. Needs CHIAKI_IOS_TEAM.
#   -m URL    with -a: also write manifest.plist and install.html for an itms-services://
#             install link (scripts/ipados/make-manifest.sh). URL is the https:// folder where
#             the owner uploads the .ipa and both files. The script publishes nothing.
#   -c        clean: delete the build folder first (a full build from zero)
#   -h        help
#
# Default: an unsigned .ipa for AltStore and SideStore (they re-sign it with the user's Apple ID).
#   Build folder: build-release-ios (always unsigned: CHIAKI_IOS_TEAM is ignored here).
#   Output:       build-release-ios/Tetsu-<version>-unsigned.ipa
#
# -a: an ad-hoc .ipa for the iPads registered in the owner's paid team (it runs for one year).
#   CHIAKI_IOS_TEAM=ABCDE12345 scripts/release-ipados.sh -a
#   Build folder: build-release-ios-adhoc (Xcode project from build-ipados.sh -x, signed for the team).
#   Steps: xcodebuild archive (with scripts/ipados/Archive.xcconfig), add the notices to the
#   archived app, xcodebuild -exportArchive with scripts/ipados/ExportOptions-adhoc.plist plus
#   teamID from CHIAKI_IOS_TEAM (the export signs the app again).
#   Output:       build-release-ios-adhoc/Tetsu-<version>-adhoc.ipa
#                 build-release-ios-adhoc/manifest.plist and install.html (with -m)
#
# Rules (CON-706):
#   - The script refuses a git tree with uncommitted changes to tracked files.
#   - The app gets TetsuSourceCommit (the commit hash) in its Info.plist, and COPYING and
#     LICENSES/ in the bundle (AGPL-3.0).
#   - No secret is stored in the repository.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
clean=0
adhoc=0
manifest_url=""

while getopts "acm:h" opt; do
	case "$opt" in
		a) adhoc=1 ;;
		m) manifest_url="$OPTARG" ;;
		c) clean=1 ;;
		h) sed -n '2,29p' "$0"; exit 0 ;;
		*) exit 2 ;;
	esac
done
shift $((OPTIND - 1))

die() { echo "error: $*" >&2; exit 1; }

(( $# == 0 )) || die "unexpected argument: $1 (see -h)"
team="${CHIAKI_IOS_TEAM:-}"
if (( adhoc )) && [[ -z "$team" ]]; then
	die "-a (ad-hoc .ipa) needs CHIAKI_IOS_TEAM=<team id> of a paid Apple Developer team; nothing was built"
fi
if [[ -n "$manifest_url" ]]; then
	(( adhoc )) || die "-m (install page) is for the ad-hoc .ipa only: add -a"
	[[ "$manifest_url" == https://?* ]] || die "-m needs an https:// URL (iPadOS installs only over HTTPS): $manifest_url"
fi
for tool in git plutil ditto shasum xcodebuild; do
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
	# --norsrc --noextattr, not --sequesterRsrc: macOS keeps com.apple.provenance on every file
	# (xattr -c cannot remove it), and --sequesterRsrc would add a __MACOSX/ folder of ._ files.
	(cd "$stage" && ditto -c -k --norsrc --noextattr --keepParent Payload "$out/$name")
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

build_opts=()
(( clean )) && build_opts+=(-c)

if (( ! adhoc )); then
	build_dir="$root/build-release-ios"
	echo "==> Building Tetsu for iPadOS, unsigned, in $build_dir (commit $commit)"
	env -u CHIAKI_IOS_TEAM "$root/scripts/build-ipados.sh" -b "$build_dir" ${build_opts[@]+"${build_opts[@]}"}

	app="$build_dir/macos/Release-iphoneos/Tetsu.app"
	[[ -f "$app/Info.plist" ]] || die "$app was not built"
	version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Info.plist")"
	ipa="$build_dir/Tetsu-$version-unsigned.ipa"
	make_ipa "$app" "$build_dir" "$(basename "$ipa")"
	print_result "$ipa"
	exit 0
fi

# Ad-hoc: archive, add the notices, export (the export signs for the team).
build_dir="$root/build-release-ios-adhoc"
archive="$build_dir/Tetsu.xcarchive"
export_dir="$build_dir/export"
echo "==> Making the Xcode project for team $team in $build_dir (commit $commit)"
CHIAKI_IOS_TEAM="$team" "$root/scripts/build-ipados.sh" -b "$build_dir" -x ${build_opts[@]+"${build_opts[@]}"}

echo "==> Archiving Tetsu (scheme ChiakiPad, Release)"
rm -rf "$archive" "$export_dir"
xcodebuild archive -project "$build_dir/chiaki.xcodeproj" -scheme ChiakiPad -configuration Release \
	-destination generic/platform=iOS -archivePath "$archive" \
	-xcconfig "$root/scripts/ipados/Archive.xcconfig" \
	DEVELOPMENT_TEAM="$team" -allowProvisioningUpdates -quiet

app="$archive/Products/Applications/Tetsu.app"
[[ -f "$app/Info.plist" ]] || die "the archive has no Tetsu.app: $archive"
add_notices "$app"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Info.plist")"

# The committed plist has no team ID; add it to a copy in the build folder.
options="$build_dir/ExportOptions-adhoc.plist"
cp "$root/scripts/ipados/ExportOptions-adhoc.plist" "$options"
plutil -replace teamID -string "$team" "$options"

echo "==> Exporting the ad-hoc .ipa for team $team"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$export_dir" \
	-exportOptionsPlist "$options" -allowProvisioningUpdates

exported="$(find "$export_dir" -maxdepth 1 -name '*.ipa' | head -1)"
[[ -n "$exported" ]] || die "xcodebuild -exportArchive made no .ipa in $export_dir"
ipa="$build_dir/Tetsu-$version-adhoc.ipa"
mv -f "$exported" "$ipa"
print_result "$ipa"

if [[ -n "$manifest_url" ]]; then
	echo
	"$root/scripts/ipados/make-manifest.sh" "$manifest_url" "$ipa" "$build_dir"
fi
