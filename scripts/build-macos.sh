#!/bin/bash
# Configure, build and test chiaki-ng on macOS arm64 with Homebrew dependencies.
# This is the BASELINE.md C3 recipe. Step 5 of PLAN.md replaces Homebrew with a fork-built, pinned dependency set.
#
# Usage: scripts/build-macos.sh [options]
#   -b DIR    build directory (default: build)
#   -t TYPE   CMAKE_BUILD_TYPE (default: Release)
#   -c        clean: delete the build directory first
#   -n        no tests: skip chiaki-unit and chiaki-macos-tests
#   -l        lib only: no Qt GUI and no macOS app (BASELINE.md C2)
#   -m        lib and the native macOS app (macos/) only, without Qt
#   -x        Xcode project: configure lib/ and the macOS app, without Qt, into
#             <build dir>-xcode with the Xcode generator. No build and no tests: build in
#             Xcode or with xcodebuild (the script prints the commands). -t sets the
#             configuration in the printed xcodebuild command.
#   -h        help
#
# By default the script builds lib/, the Qt GUI (gui/) and the native SwiftUI app (macos/)
# with Ninja, then runs chiaki-unit and chiaki-macos-tests.
#
# Prerequisites (once):
#   brew install cmake ninja pkg-config qt@6 ffmpeg openssl@3 opus \
#       sdl2 libplacebo little-cms2 speexdsp protobuf protobuf@29 nasm
#   git submodule update --init --recursive
# The script creates .venv with Python protobuf matched to protoc (see BASELINE.md §8).
#
# Running the app after a successful build (default build dir shown):
#   open build/gui/chiaki.app                        # like double-clicking it in Finder
#   build/gui/chiaki.app/Contents/MacOS/chiaki       # in the terminal, logs go to stdout
#   build/gui/chiaki.app/Contents/MacOS/chiaki list  # list registered consoles (nicknames)
#   build/gui/chiaki.app/Contents/MacOS/chiaki stream <nickname> <host-ip>   # stream directly
#   build/gui/chiaki.app/Contents/MacOS/chiaki --opengl   # if Vulkan shows a blank window
#   build/gui/chiaki.app/Contents/MacOS/chiaki --help     # all flags
#   CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test \
#     build/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac   # native app on a test settings domain
# With -x, the Xcode app is in build-xcode/macos/<Config>/ChiakiMac.app.
# The app is not deployed: it links Homebrew's libraries in place and runs only on this Mac.
# To use the PS5, first register it in the app (Add console > PIN from the PS5's
# Settings > System > Remote Play > Pair Device). macOS asks for Local Network access on
# first launch; allow it, or the app cannot discover the console.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="build"
build_type="Release"
clean=0
run_tests=1
gui=ON
macos_app=ON
xcode=0

while getopts "b:t:cnlmxh" opt; do
	case "$opt" in
		b) build_dir="$OPTARG" ;;
		t) build_type="$OPTARG" ;;
		c) clean=1 ;;
		n) run_tests=0 ;;
		l) gui=OFF; macos_app=OFF ;;
		m) gui=OFF; macos_app=ON ;;
		x) xcode=1 ;;
		h) sed -n '2,40p' "$0"; exit 0 ;;
		*) exit 2 ;;
	esac
done

[[ "$build_dir" = /* ]] || build_dir="$root/$build_dir"
if (( xcode )); then
	# The Xcode project gets its own folder, next to the Ninja one
	build_dir="${build_dir%/}-xcode"
	gui=OFF
	macos_app=ON
fi

die() { echo "error: $*" >&2; exit 1; }

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "this script targets macOS arm64"
command -v brew >/dev/null || die "Homebrew not found"
for tool in cmake protoc pkg-config; do
	command -v "$tool" >/dev/null || die "$tool not found (brew install $tool)"
done
if (( xcode )); then
	command -v xcodebuild >/dev/null || die "xcodebuild not found (install Xcode)"
else
	command -v ninja >/dev/null || die "ninja not found (brew install ninja)"
fi
[[ -f "$root/third-party/nanopb/CMakeLists.txt" ]] || die "submodules missing: git submodule update --init --recursive"

P="$(brew --prefix)"

# Downloads of the pinned libraries in cmake/Dependencies.cmake, shared by all build folders
export CPM_SOURCE_CACHE="${CPM_SOURCE_CACHE:-$HOME/.cache/CPM}"

# Python with a protobuf runtime that matches protoc's major.minor; nanopb's generator needs it.
venv="$root/.venv"
protoc_ver="$(protoc --version | awk '{print $2}')"          # e.g. 36.2
want="7.${protoc_ver%%.*}.$(cut -d. -f2 <<<"$protoc_ver")"  # protoc 36.2 -> python protobuf 7.36.2
want_mm="${want%.*}"                                          # 7.36
if [[ ! -x "$venv/bin/python" ]]; then
	python3 -m venv "$venv"
fi
have="$("$venv/bin/python" -c 'import google.protobuf as p; print(p.__version__)' 2>/dev/null || true)"
if [[ "${have%.*}" != "$want_mm" ]]; then
	echo "==> Installing Python protobuf ${want_mm}.x into .venv (protoc is $protoc_ver)"
	"$venv/bin/pip" install --quiet "protobuf>=${want_mm},<${want%%.*}.$(( $(cut -d. -f2 <<<"$want_mm") + 1 ))"
fi
py="$venv/bin/python"

if (( clean )); then
	echo "==> Removing $build_dir"
	rm -rf "$build_dir"
fi

ssl="$P/opt/openssl@3"
if (( xcode )); then
	# Xcode is multi-configuration: it ignores CMAKE_BUILD_TYPE and compile_commands.json
	generator_args=(-G Xcode -DCMAKE_XCODE_GENERATE_SCHEME=ON)
else
	generator_args=(-G Ninja -DCMAKE_BUILD_TYPE="$build_type" -DCMAKE_EXPORT_COMPILE_COMMANDS=ON)
fi
cmake_args=(
	-S "$root" -B "$build_dir" "${generator_args[@]}"
	-DCHIAKI_ENABLE_CLI=OFF   # argp.h is missing on macOS (BASELINE.md §5)
	-DCHIAKI_ENABLE_GUI="$gui"
	-DCHIAKI_ENABLE_MACOS_APP="$macos_app"
	-DCHIAKI_ENABLE_STEAM_SHORTCUT="$gui"   # only the Qt GUI uses it, and it needs Qt
	-DOPENSSL_ROOT_DIR="$ssl"
	-DOPENSSL_INCLUDE_DIR="$ssl/include"
	-DOPENSSL_CRYPTO_LIBRARY="$ssl/lib/libcrypto.dylib"
	-DOPENSSL_SSL_LIBRARY="$ssl/lib/libssl.dylib"
	-DCMAKE_PREFIX_PATH="$ssl;$P/opt/qt@6;$P/opt/protobuf@29"
	-DPYTHON_EXECUTABLE="$py" -DPython_EXECUTABLE="$py" -DPython3_EXECUTABLE="$py"
)

if (( xcode )); then
	echo "==> Configuring the Xcode project (GUI=$gui, macOS app=$macos_app) in $build_dir"
else
	echo "==> Configuring ($build_type, GUI=$gui, macOS app=$macos_app) in $build_dir"
fi
cmake "${cmake_args[@]}"

if (( xcode )); then
	project="$build_dir/chiaki.xcodeproj"
	[[ -d "$project" ]] || die "$project was not made"
	cat <<EOF

==> Xcode project ready: $project

Open it in Xcode, then pick the ChiakiMac scheme:
  open "$project"
Or build it in the terminal:
  xcodebuild -project "$project" -scheme ChiakiMac -configuration $build_type build
The app is then in $build_dir/macos/$build_type/ChiakiMac.app.
Make new files on disk, not with Xcode's New File menu: the next CMake run drops them.
EOF
	exit 0
fi

echo "==> Building"
CPATH="$P/opt/ffmpeg/include${CPATH:+:$CPATH}" cmake --build "$build_dir"

if (( run_tests )); then
	echo "==> Running tests (baseline: 125 of 125)"
	"$build_dir/test/chiaki-unit" --no-fork
	if [[ -x "$build_dir/macos/chiaki-macos-tests" ]]; then
		echo "==> Running macOS app tests"
		"$build_dir/macos/chiaki-macos-tests" "$root/macos/Tests/Fixtures"
	fi
fi

if [[ "$gui" == ON ]]; then
	app="$(find "$build_dir/gui" -maxdepth 2 -name '*.app' -type d | head -1)"
	if [[ -n "$app" ]]; then
		bin="$app/Contents/MacOS/chiaki"
		cat <<EOF

==> Build succeeded: $app

Run it:
  # Launch like a normal app
  open "$app"
  # Launch in this terminal, with logs
  "$bin"
  # List registered consoles, then stream straight to one
  "$bin" list
  "$bin" stream <nickname> <host-ip>
  # Fall back to OpenGL if the window stays blank; see all options
  "$bin" --opengl
  "$bin" --help

First run: allow Local Network access when macOS asks, then add your PS5 and
pair it with the PIN from PS5 Settings > System > Remote Play > Pair Device.
This build uses Homebrew's libraries in place, so it runs only on this Mac.
EOF
	fi
fi
