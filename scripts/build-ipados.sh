#!/bin/bash
# Configure and build chiaki-ng for iPadOS (arm64) with the Xcode generator.
# Contract C1 of docs/ipados/README.md. Task S writes it; task K extends it (ChiakiPad.app
# and the iPadOS test runner, contracts C3 and C9).
#
# Usage: scripts/build-ipados.sh [options]
#   -b DIR    build directory (default: build-ipados, or build-ipados-sim with -s)
#   -s        build for the iOS Simulator (arm64) instead of a device
#   -t TYPE   configuration (default: Release)
#   -c        clean: delete the build directory first
#   -x        configure only: make the Xcode project, do not build
#   -u DEV    after the build, run chiaki-unit and chiaki-macos-tests in the Simulator
#             device DEV (a name or a UDID; it is booted if needed). Needs -s.
#   -d DEV    build ChiakiPad for the connected iPad DEV (a UDID, or the name that
#             `xcrun xctrace list devices` shows) with xcodebuild -destination id=<UDID>
#             -allowProvisioningDeviceRegistration. This registers a new iPad with the team
#             (fixes "Your team has no devices"). Needs CHIAKI_IOS_TEAM; not with -s.
#   -h        help
#
# Signing:
#   Without CHIAKI_IOS_TEAM the device build is unsigned (CODE_SIGNING_ALLOWED=NO): it
#   proves that everything compiles and links, but it cannot be installed.
#   With CHIAKI_IOS_TEAM=<team id> the device build is signed with Xcode's automatic
#   signing for that team (a free Apple ID works; the app then runs for 7 days).
#     CHIAKI_IOS_TEAM=ABCDE12345 scripts/build-ipados.sh -b build-ipados
#   The team ID is in Xcode > Settings > Accounts, or in the generated project's
#   Signing & Capabilities tab. Simulator builds are never signed for a team.
#   A new iPad: connect it, then build once for it (after that, Xcode or -d both work):
#     CHIAKI_IOS_TEAM=ABCDE12345 scripts/build-ipados.sh -b build-ipados -d "My iPad"
#
# Output (Release shown):
#   <dir>/macos/Release-iphoneos/ChiakiPad.app                   (device)
#   <dir>/macos/Release-iphonesimulator/ChiakiPad.app            (-s)
#   <dir>/ipados/spike/Release-iphoneos/ChiakiSpike.app          (device)
#   <dir>/ipados/spike/Release-iphonesimulator/ChiakiSpike.app   (-s)
#   <dir>/test/Release-iphonesimulator/chiaki-unit               (-s)
#   <dir>/macos/Release-iphonesimulator/chiaki-macos-tests       (-s; prints "N of N iPadOS tests passed")
#
# Prerequisites (once): Xcode with the iOS SDK and an iOS Simulator runtime, and
#   brew install cmake protobuf
#   git submodule update --init --recursive
# OpenSSL for iOS is built by scripts/build-openssl-ios.sh (called below; it does nothing
# when the output exists). opus and speexdsp come through CPM (cmake/Dependencies.cmake).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_dir=""
build_type="Release"
clean=0
sim=0
configure_only=0
test_device=""
pad_device=""

while getopts "b:st:cxu:d:h" opt; do
	case "$opt" in
		b) build_dir="$OPTARG" ;;
		s) sim=1 ;;
		t) build_type="$OPTARG" ;;
		c) clean=1 ;;
		x) configure_only=1 ;;
		u) test_device="$OPTARG" ;;
		d) pad_device="$OPTARG" ;;
		h) sed -n '2,43p' "$0"; exit 0 ;;
		*) exit 2 ;;
	esac
done

die() { echo "error: $*" >&2; exit 1; }

if [[ -z "$build_dir" ]]; then
	if (( sim )); then build_dir="build-ipados-sim"; else build_dir="build-ipados"; fi
fi
[[ "$build_dir" = /* ]] || build_dir="$root/$build_dir"
[[ -z "$test_device" ]] || (( sim )) || die "-u needs -s (tests run in the Simulator)"
if [[ -n "$pad_device" ]]; then
	(( ! sim )) || die "-d builds for an iPad, not for the Simulator: remove -s"
	[[ -n "${CHIAKI_IOS_TEAM:-}" ]] || die "-d needs CHIAKI_IOS_TEAM=<team id> (device registration needs a team)"
	(( ! configure_only )) || die "-d builds: remove -x"
fi

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "this script runs on an Apple Silicon Mac"
for tool in cmake protoc xcodebuild xcrun; do
	command -v "$tool" >/dev/null || die "$tool not found"
done
[[ -f "$root/third-party/nanopb/CMakeLists.txt" ]] || die "submodules missing: git submodule update --init --recursive"

if (( sim )); then sdk=iphonesimulator; else sdk=iphoneos; fi
xcrun --sdk "$sdk" --show-sdk-path >/dev/null 2>&1 || die "SDK $sdk not found (install it in Xcode)"

# Downloads of the pinned libraries in cmake/Dependencies.cmake, shared by all build folders
export CPM_SOURCE_CACHE="${CPM_SOURCE_CACHE:-$HOME/.cache/CPM}"

# Python with a protobuf runtime that matches protoc's major.minor; nanopb's generator
# needs it. Same .venv and rule as scripts/build-macos.sh.
venv="$root/.venv"
protoc_ver="$(protoc --version | awk '{print $2}')"
want="7.${protoc_ver%%.*}.$(cut -d. -f2 <<<"$protoc_ver")"
want_mm="${want%.*}"
if [[ ! -x "$venv/bin/python" ]]; then
	python3 -m venv "$venv"
fi
have="$("$venv/bin/python" -c 'import google.protobuf as p; print(p.__version__)' 2>/dev/null || true)"
if [[ "${have%.*}" != "$want_mm" ]]; then
	echo "==> Installing Python protobuf ${want_mm}.x into .venv (protoc is $protoc_ver)"
	"$venv/bin/pip" install --quiet "protobuf>=${want_mm},<${want%%.*}.$(( $(cut -d. -f2 <<<"$want_mm") + 1 ))"
fi
py="$venv/bin/python"

# Static OpenSSL for this SDK (cmake/ios/ChiakiIOS.cmake finds it)
"$root/scripts/build-openssl-ios.sh" -s "$sdk"

if (( clean )); then
	echo "==> Removing $build_dir"
	rm -rf "$build_dir"
fi

team="${CHIAKI_IOS_TEAM:-}"
(( sim )) && team=""
sign_args=()
build_args=()
if [[ -n "$team" ]]; then
	sign_args=(
		-DCMAKE_XCODE_ATTRIBUTE_DEVELOPMENT_TEAM="$team"
		-DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_STYLE=Automatic
		-DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY="Apple Development"
		-DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=YES
	)
	# A free team has no registered device: let xcodebuild register the connected iPad.
	build_args=(-allowProvisioningUpdates -allowProvisioningDeviceRegistration)
	signing="signed for team $team"
else
	sign_args=(
		-DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO
		-DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO
		-DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY=
	)
	build_args=(CODE_SIGNING_ALLOWED=NO)
	signing="unsigned"
fi

echo "==> Configuring for $sdk ($signing) in $build_dir"
cmake -S "$root" -B "$build_dir" -G Xcode \
	-DCMAKE_SYSTEM_NAME=iOS \
	-DCMAKE_OSX_SYSROOT="$sdk" \
	-DCMAKE_OSX_ARCHITECTURES=arm64 \
	-DCMAKE_OSX_DEPLOYMENT_TARGET=27.0 \
	-DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO \
	-DCHIAKI_ENABLE_CLI=OFF \
	-DPYTHON_EXECUTABLE="$py" -DPython_EXECUTABLE="$py" -DPython3_EXECUTABLE="$py" \
	"${sign_args[@]}"

project="$build_dir/chiaki.xcodeproj"
if (( configure_only )); then
	if (( sim )); then target_hint="an iPad Simulator"; else target_hint="your iPad (a device)"; fi
	cat <<EOF

==> Xcode project ready: $project
Open it, pick the ChiakiPad (or ChiakiSpike) scheme and $target_hint, then Run:
  open "$project"
This folder is for $sdk only: OpenSSL is linked for that SDK.
EOF
	exit 0
fi

if [[ -n "$pad_device" ]]; then
	# A UDID as given, or the UDID of the device with this name ("Name (27.2) (UDID)")
	if [[ "$pad_device" =~ ^[0-9A-Fa-f-]{20,}$ ]]; then
		pad_id="$pad_device"
	else
		pad_id="$(xcrun xctrace list devices 2>/dev/null | grep -F "$pad_device (" \
			| grep -oE '\([0-9A-Fa-f-]{20,}\)$' | head -1 | tr -d '()' || true)"
		[[ -n "$pad_id" ]] || die "device $pad_device not found: connect it and check xcrun xctrace list devices"
	fi
	echo "==> Building ChiakiPad ($build_type) for device $pad_id; registers it with team $team if needed"
	xcodebuild -project "$project" -scheme ChiakiPad -configuration "$build_type" \
		-destination "id=$pad_id" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
		-quiet build
else
	echo "==> Building ($build_type)"
	cmake --build "$build_dir" --config "$build_type" -- -quiet "${build_args[@]}"
fi

app="$build_dir/ipados/spike/$build_type-$sdk/ChiakiSpike.app"
pad_app="$build_dir/macos/$build_type-$sdk/ChiakiPad.app"
unit="$build_dir/test/$build_type-$sdk/chiaki-unit"
app_tests="$build_dir/macos/$build_type-$sdk/chiaki-macos-tests"

if [[ -n "$test_device" ]]; then
	[[ -x "$unit" ]] || die "$unit was not built"
	state="$(xcrun simctl list devices | grep -F "$test_device" | head -1 || true)"
	[[ -n "$state" ]] || die "Simulator device $test_device not found (xcrun simctl list devices)"
	if [[ "$state" != *"(Booted)"* ]]; then
		echo "==> Booting Simulator $test_device"
		xcrun simctl boot "$test_device"
	fi
	echo "==> Running chiaki-unit in the Simulator ($test_device)"
	xcrun simctl spawn "$test_device" "$unit" --no-fork
	if [[ -x "$app_tests" ]]; then
		echo "==> Running chiaki-macos-tests in the Simulator ($test_device)"
		xcrun simctl spawn "$test_device" "$app_tests" "$root/macos/Tests/Fixtures"
	fi
fi

echo
for built in "$pad_app" "$app"; do
	if [[ -d "$built" ]]; then
		echo "==> Built ($signing): $built"
	fi
done
