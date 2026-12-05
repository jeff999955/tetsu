#!/bin/bash
# Build static OpenSSL (libcrypto, libssl) for iOS and iPadOS from one pinned release.
# Task TSK-601 of docs/ipados/ (contract CON-602 of docs/ipados/README.md).
#
# Usage: scripts/build-openssl-ios.sh [options]
#   -s SDK    build only this SDK: iphoneos or iphonesimulator (default: both)
#   -f        force: delete the output folder and build again
#   -h        help
#
# Output, one folder per SDK, arm64 only, minimum iOS 27.0:
#   ~/.cache/chiaki-deps/openssl-<version>-iphoneos/{include,lib}
#   ~/.cache/chiaki-deps/openssl-<version>-iphonesimulator/{include,lib}
# CHIAKI_DEPS_DIR changes ~/.cache/chiaki-deps. The script does nothing for an SDK whose
# output folder already has lib/libcrypto.a, unless -f is given.
#
# The source archive is checked against the pinned SHA-256 before it is used.
# To update OpenSSL: change OPENSSL_VERSION and OPENSSL_SHA256 (the release's .sha256 file).
set -euo pipefail

OPENSSL_VERSION="3.6.4"
OPENSSL_SHA256="9bffaa1ad1e07b354c21bd3324ec02fa15579f45a7d0494b3e74bc449b7333ef"
OPENSSL_URL="https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz"
IOS_MIN="27.0"

deps="${CHIAKI_DEPS_DIR:-$HOME/.cache/chiaki-deps}"
sdks=(iphoneos iphonesimulator)
force=0

while getopts "s:fh" opt; do
	case "$opt" in
		s) sdks=("$OPTARG") ;;
		f) force=1 ;;
		h) sed -n '2,17p' "$0"; exit 0 ;;
		*) exit 2 ;;
	esac
done

die() { echo "error: $*" >&2; exit 1; }

[[ "$(uname -s)" == Darwin ]] || die "this script runs on macOS"
command -v xcrun >/dev/null || die "xcrun not found (install Xcode)"
command -v perl >/dev/null || die "perl not found"

mkdir -p "$deps/src"
archive="$deps/src/openssl-${OPENSSL_VERSION}.tar.gz"

fetch() {
	if [[ -f "$archive" ]] && [[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == "$OPENSSL_SHA256" ]]; then
		return
	fi
	echo "==> Downloading OpenSSL $OPENSSL_VERSION"
	curl -fL --retry 3 -o "$archive.part" "$OPENSSL_URL"
	local got
	got="$(shasum -a 256 "$archive.part" | awk '{print $1}')"
	if [[ "$got" != "$OPENSSL_SHA256" ]]; then
		rm -f "$archive.part"
		die "SHA-256 mismatch for $OPENSSL_URL: got $got, want $OPENSSL_SHA256"
	fi
	mv "$archive.part" "$archive"
}

build_sdk() {
	local sdk="$1" target min_flag
	case "$sdk" in
		iphoneos)
			target="ios64-xcrun"
			min_flag="-mios-version-min=$IOS_MIN" ;;
		iphonesimulator)
			target="iossimulator-arm64-xcrun"
			min_flag="-mios-simulator-version-min=$IOS_MIN" ;;
		*) die "unknown SDK $sdk (iphoneos or iphonesimulator)" ;;
	esac

	local out="$deps/openssl-${OPENSSL_VERSION}-${sdk}"
	if (( force )); then
		rm -rf "$out"
	fi
	if [[ -f "$out/lib/libcrypto.a" && -f "$out/lib/libssl.a" ]]; then
		echo "==> OpenSSL $OPENSSL_VERSION for $sdk exists: $out"
		return
	fi
	xcrun --sdk "$sdk" --show-sdk-path >/dev/null 2>&1 || die "SDK $sdk not found (install it in Xcode)"

	fetch
	local work
	work="$(mktemp -d "${TMPDIR:-/tmp}/openssl-ios.XXXXXX")"
	trap 'rm -rf "$work"' RETURN
	tar -xzf "$archive" -C "$work"
	local src="$work/openssl-${OPENSSL_VERSION}"

	echo "==> Building OpenSSL $OPENSSL_VERSION for $sdk ($target, minimum $IOS_MIN)"
	# The *-xcrun targets find clang and the SDK with xcrun. No shared libraries, no
	# loadable modules or engines: an iOS app links everything statically.
	if ! (
		cd "$src"
		./Configure "$target" \
			--prefix="$out" --openssldir="$out/ssl" --libdir=lib \
			no-shared no-module no-engine no-dso no-tests no-docs no-apps \
			"$min_flag"
		make -j"$(sysctl -n hw.ncpu)" build_libs
		make install_dev
	) >"$work/build.log" 2>&1; then
		tail -40 "$work/build.log" >&2
		die "OpenSSL build for $sdk failed"
	fi
	rm -rf "$out/lib/pkgconfig" "$out/lib/cmake"
	lipo -info "$out/lib/libcrypto.a"
	echo "==> Done: $out"
}

for sdk in "${sdks[@]}"; do
	build_sdk "$sdk"
done
