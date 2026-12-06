#!/bin/bash
# Build, sign, notarize and package the Mac release of Tetsu as a DMG.
# Task TSK-702 of docs/distribution/ (contract CON-706 of docs/distribution/README.md).
#
# Usage: scripts/release-macos.sh [options]
#   -b DIR    build directory (default: build-release). The script deletes it first.
#   -h        help
#
# Secrets come only from the environment, never from the repository:
#   TETSU_SIGN_IDENTITY   a "Developer ID Application: ..." identity in your keychain.
#                         Without it the app is signed ad-hoc: for testing only.
#   TETSU_NOTARY_PROFILE  a profile name made with `xcrun notarytool store-credentials`.
#                         Without it the script does not notarize. Needs TETSU_SIGN_IDENTITY.
#
# Steps:
#   1. Refuse to run if the git tree has a change (git status --porcelain is not empty).
#   2. Make a fresh build with CHIAKI_MAC_STATIC_DEPS=ON: the pinned static speexdsp and
#      Homebrew's static libcrypto.a, so Tetsu.app links nothing from /opt/homebrew.
#      Run chiaki-unit and chiaki-macos-tests; stop unless each says "N of N".
#   3. Remove the build's Contents/MacOS/Tetsu.d (a Swift dependency list, not code).
#      Write the commit into Info.plist as TetsuSourceCommit. Copy LICENSES/ and COPYING
#      into Contents/Resources/Licenses/.
#   4. Sign the nested code, then the app: hardened runtime, scripts/macos/Tetsu.entitlements,
#      and a secure timestamp with a real identity.
#   5. With TETSU_NOTARY_PROFILE: notarize the app and staple the ticket.
#   6. Make Tetsu-<version>.dmg with scripts/macos-dmg.sh and sign it. With
#      TETSU_NOTARY_PROFILE: notarize the DMG and staple the ticket.
#   7. Print the paths and the SHA-256 of the DMG.
#
# Prerequisites: those of scripts/build-macos.sh (brew install cmake ninja pkg-config
# openssl@3 protobuf protobuf@29 nasm; git submodule update --init --recursive).
# speexdsp and opus come from cmake/Dependencies.cmake. The DMG step downloads the pinned
# dmgbuild wheels (scripts/macos/dmgbuild-requirements.txt) unless DMGBUILD is set.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="build-release"

while getopts "b:h" opt; do
	case "$opt" in
		b) build_dir="$OPTARG" ;;
		h) sed -n '2,33p' "$0"; exit 0 ;;
		*) exit 2 ;;
	esac
done

[[ "$build_dir" = /* ]] || build_dir="$root/$build_dir"

die() { echo "error: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

sign_identity="${TETSU_SIGN_IDENTITY:-}"
notary_profile="${TETSU_NOTARY_PROFILE:-}"

# --- 1. A clean tree: the app must say exactly which commit it was built from ---------------

cd "$root"
dirty="$(git status --porcelain)"
if [[ -n "$dirty" ]]; then
	echo "$dirty" >&2
	die "the git tree has changes. Commit or stash them first: a release is built from one commit."
fi
commit="$(git rev-parse HEAD)"

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "this script targets macOS arm64"
command -v brew >/dev/null || die "Homebrew not found"
for tool in cmake ninja protoc codesign ditto hdiutil plutil shasum; do
	command -v "$tool" >/dev/null || die "$tool not found"
done
[[ -f "$root/third-party/nanopb/CMakeLists.txt" ]] || die "submodules missing: git submodule update --init --recursive"
if [[ -n "$notary_profile" ]]; then
	[[ -n "$sign_identity" ]] || die "TETSU_NOTARY_PROFILE needs TETSU_SIGN_IDENTITY: Apple notarizes only Developer ID signatures"
	command -v xcrun >/dev/null || die "xcrun not found (install Xcode)"
fi

P="$(brew --prefix)"
ssl="$P/opt/openssl@3"
[[ -f "$ssl/lib/libcrypto.a" ]] || die "$ssl/lib/libcrypto.a not found (brew install openssl@3)"

if [[ -n "$sign_identity" ]]; then
	echo "Signing identity: $sign_identity"
else
	echo "TETSU_SIGN_IDENTITY is not set: the app is signed ad-hoc. This build is for testing only."
fi
if [[ -n "$notary_profile" ]]; then
	echo "Notary profile: $notary_profile"
else
	echo "TETSU_NOTARY_PROFILE is not set: no notarization. Other Macs will refuse to open the app."
fi

# --- 2. Fresh static build and the tests ---------------------------------------------------

export CPM_SOURCE_CACHE="${CPM_SOURCE_CACHE:-$HOME/.cache/CPM}"

# Python with a protobuf runtime that matches protoc (the same rule as scripts/build-macos.sh)
venv="$root/.venv"
protoc_ver="$(protoc --version | awk '{print $2}')"
want="7.${protoc_ver%%.*}.$(cut -d. -f2 <<<"$protoc_ver")"
want_mm="${want%.*}"
if [[ ! -x "$venv/bin/python" ]]; then
	python3 -m venv "$venv"
fi
have="$("$venv/bin/python" -c 'import google.protobuf as p; print(p.__version__)' 2>/dev/null || true)"
if [[ "${have%.*}" != "$want_mm" ]]; then
	step "Installing Python protobuf ${want_mm}.x into .venv (protoc is $protoc_ver)"
	"$venv/bin/pip" install --quiet "protobuf>=${want_mm},<${want%%.*}.$(( $(cut -d. -f2 <<<"$want_mm") + 1 ))"
fi
py="$venv/bin/python"

step "Fresh build in $build_dir (CHIAKI_MAC_STATIC_DEPS=ON)"
rm -rf "$build_dir"
cmake -S "$root" -B "$build_dir" -G Ninja -DCMAKE_BUILD_TYPE=Release \
	-DCHIAKI_ENABLE_CLI=OFF \
	-DCHIAKI_ENABLE_MACOS_APP=ON \
	-DCHIAKI_MAC_STATIC_DEPS=ON \
	-DOPENSSL_ROOT_DIR="$ssl" \
	-DOPENSSL_INCLUDE_DIR="$ssl/include" \
	-DOPENSSL_CRYPTO_LIBRARY="$ssl/lib/libcrypto.a" \
	-DOPENSSL_SSL_LIBRARY="$ssl/lib/libssl.a" \
	-DCMAKE_PREFIX_PATH="$ssl;$P/opt/protobuf@29" \
	-DPYTHON_EXECUTABLE="$py" -DPython_EXECUTABLE="$py" -DPython3_EXECUTABLE="$py"
cmake --build "$build_dir"

# Each test tool must exit 0 and print "N of N"; a count that differs is a failure
check_count() { # <log> <pattern with N1 and N2 as the two numbers> <name>
	local line
	line="$(grep -E "$2" "$1" | tail -1 || true)"
	[[ -n "$line" ]] || die "$3: no result line in $1"
	echo "$3: $line"
	read -r a b < <(sed -E "s/^([0-9]+) of ([0-9]+).*/\1 \2/" <<<"$line")
	[[ "$a" == "$b" ]] || die "$3: $a of $b, not all tests passed"
}

step "Running chiaki-unit"
unit_log="$build_dir/chiaki-unit.log"
"$build_dir/test/chiaki-unit" --no-fork > "$unit_log" 2>&1 || { tail -20 "$unit_log" >&2; die "chiaki-unit failed (log: $unit_log)"; }
check_count "$unit_log" '^[0-9]+ of [0-9]+ \(100%\) tests successful' chiaki-unit

step "Running chiaki-macos-tests"
mac_log="$build_dir/chiaki-macos-tests.log"
"$build_dir/macos/chiaki-macos-tests" "$root/macos/Tests/Fixtures" > "$mac_log" 2> "$mac_log.stderr" \
	|| { tail -20 "$mac_log" >&2; die "chiaki-macos-tests failed (logs: $mac_log, $mac_log.stderr)"; }
check_count "$mac_log" '^[0-9]+ of [0-9]+ macOS tests passed' chiaki-macos-tests

# --- 3. Bundle contents: no build files, the commit, the licences ---------------------------

app="$build_dir/macos/Tetsu.app"
exe="$app/Contents/MacOS/Tetsu"
plist="$app/Contents/Info.plist"
[[ -x "$exe" ]] || die "$exe was not made"

step "Preparing $app"
# Ninja's Swift build leaves its dependency list Tetsu.d next to the executable. It is not
# code, it holds build paths, and a file in Contents/MacOS that is not code breaks
# codesign --strict and notarization.
find "$app/Contents/MacOS" -name '*.d' -type f -print -delete

# Every Mach-O file in the app must link only system libraries
macho_files=()
while IFS= read -r -d '' f; do
	if file -b "$f" | grep -q 'Mach-O'; then
		macho_files+=("$f")
	fi
done < <(find "$app" -type f -print0)
for f in "${macho_files[@]}"; do
	if otool -L "$f" | tail -n +2 | grep -q '/opt/homebrew\|/usr/local'; then
		otool -L "$f" >&2
		die "$f links a library outside the system"
	fi
done
echo "Mach-O files: ${#macho_files[@]}, none links /opt/homebrew or /usr/local"

plutil -replace TetsuSourceCommit -string "$commit" "$plist"
echo "TetsuSourceCommit: $commit"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"

licenses="$app/Contents/Resources/Licenses"
rm -rf "$licenses"
mkdir -p "$licenses"
cp "$root"/LICENSES/* "$licenses/"
cp "$root/COPYING" "$licenses/COPYING"
echo "Licences: $(ls "$licenses" | tr '\n' ' ')"

# --- 4. Signature ---------------------------------------------------------------------------

step "Signing"
sign_args=(--force --options runtime)
if [[ -n "$sign_identity" ]]; then
	sign_args+=(--timestamp -s "$sign_identity")
else
	sign_args+=(-s -)
fi
# Nested code first, deepest first (none today: the libraries are static and the .metallib is
# data), then the app with the entitlements. No --deep: it would put the app's entitlements
# on nested code.
for f in "${macho_files[@]}"; do
	[[ "$f" == "$exe" ]] && continue
	echo "nested: $f"
	codesign "${sign_args[@]}" "$f"
done
while IFS= read -r -d '' bundle; do
	echo "nested: $bundle"
	codesign "${sign_args[@]}" "$bundle"
done < <(find "$app/Contents" -depth -type d \( -name '*.framework' -o -name '*.app' -o -name '*.xpc' -o -name '*.appex' \) -print0)
codesign "${sign_args[@]}" --entitlements "$root/scripts/macos/Tetsu.entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

# --- 5. Notarization of the app -------------------------------------------------------------

notarize() { # <file>
	local out
	out="$(xcrun notarytool submit "$1" --keychain-profile "$notary_profile" --wait 2>&1)" || { echo "$out" >&2; die "notarytool failed for $1"; }
	echo "$out"
	grep -q 'status: Accepted' <<<"$out" || die "notarization of $1 was not accepted (see: xcrun notarytool log <id> --keychain-profile \"$notary_profile\")"
}

if [[ -n "$notary_profile" ]]; then
	step "Notarizing the app"
	zip="$build_dir/Tetsu-notarize.zip"
	rm -f "$zip"
	ditto -c -k --keepParent "$app" "$zip"
	notarize "$zip"
	rm -f "$zip"
	xcrun stapler staple "$app"
	xcrun stapler validate "$app"
fi

# --- 6. DMG ---------------------------------------------------------------------------------

dmg="$build_dir/Tetsu-$version.dmg"
step "Making $dmg"
"$root/scripts/macos-dmg.sh" "$app" "$dmg"
if [[ -n "$sign_identity" ]]; then
	codesign --force --timestamp -s "$sign_identity" "$dmg"
else
	codesign --force -s - "$dmg"
fi
codesign --verify --verbose=2 "$dmg"
if [[ -n "$notary_profile" ]]; then
	step "Notarizing the DMG"
	notarize "$dmg"
	xcrun stapler staple "$dmg"
	xcrun stapler validate "$dmg"
fi

# --- 7. Result ------------------------------------------------------------------------------

sha="$(shasum -a 256 "$dmg" | awk '{print $1}')"
step "Release done"
if [[ -n "$notary_profile" ]]; then
	echo "Signed with $sign_identity, notarized and stapled."
elif [[ -n "$sign_identity" ]]; then
	echo "Signed with $sign_identity. NOT notarized: other Macs will refuse to open it."
else
	echo "Ad-hoc signed, NOT notarized: for testing on this Mac only. Do not publish it."
fi
echo "Commit:  $commit"
echo "App:     $app"
echo "DMG:     $dmg"
echo "SHA-256: $sha"
