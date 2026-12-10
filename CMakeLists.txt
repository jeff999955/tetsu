
cmake_minimum_required(VERSION 3.10)

# One fixed minimum OS, set before project() so every target and Info.plist use it. Fixed, not
# read from sw_vers, so the result does not depend on the build machine.
# macOS 26.0 (owner decision 2026-12-10; was 27.0 from 2026-12-03). iPadOS stays 27.0
# (CMAKE_SYSTEM_NAME=iOS, scripts/build-ipados.sh).
if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
	set(CMAKE_OSX_DEPLOYMENT_TARGET "27.0" CACHE STRING "Minimum macOS or iOS version" FORCE)
else()
	set(CMAKE_OSX_DEPLOYMENT_TARGET "26.0" CACHE STRING "Minimum macOS or iOS version" FORCE)
	# The Ninja generator passes no -target to swiftc: without this, Swift builds for the build
	# Mac's own macOS and never checks the availability of newer APIs.
	set(CMAKE_Swift_COMPILER_TARGET "arm64-apple-macosx${CMAKE_OSX_DEPLOYMENT_TARGET}" CACHE STRING
		"Swift target triple" FORCE)
endif()

project(chiaki)

# Like option(), but the value can also be AUTO
macro(tri_option name desc default)
    set("${name}" "${default}" CACHE STRING "${desc}")
    set_property(CACHE "${name}" PROPERTY STRINGS AUTO ON OFF)
endmacro()

option(CHIAKI_ENABLE_TESTS "Enable tests for Chiaki" ON)
# The native SwiftUI app in macos/ (plan docs/native-macos-ui/). macOS only.
if(APPLE AND NOT IOS)
	option(CHIAKI_ENABLE_CLI "Enable CLI for Chiaki" ON)
	option(CHIAKI_ENABLE_MACOS_APP "Native macOS app" ON)
else()
	if(IOS)
		set(CHIAKI_ENABLE_CLI OFF CACHE BOOL "Enable CLI for Chiaki" FORCE)
	else()
		option(CHIAKI_ENABLE_CLI "Enable CLI for Chiaki" ON)
	endif()
	set(CHIAKI_ENABLE_MACOS_APP OFF CACHE BOOL "Native macOS app" FORCE)
endif()
# The iPadOS app ChiakiPad.app, built from macos/ (docs/ipados/README.md, CON-601 and CON-603). iOS
# only. (The spike app of docs/ipados/TSK-601-spike.md is removed: handover OPN-608.)
if(IOS)
	option(CHIAKI_ENABLE_IPADOS_APP "iPadOS app ChiakiPad.app" ON)
else()
	set(CHIAKI_ENABLE_IPADOS_APP OFF CACHE BOOL "iPadOS app ChiakiPad.app" FORCE)
endif()
option(CHIAKI_LIB_ENABLE_OPUS "Use Opus as part of Chiaki Lib" ON)
tri_option(CHIAKI_ENABLE_SPEEX "Use speex for echo cancelling mic playback" AUTO)
option(CHIAKI_LIB_ENABLE_MBEDTLS "Use mbedtls instead of OpenSSL as part of Chiaki Lib" OFF)
option(CHIAKI_LIB_MBEDTLS_EXTERNAL_PROJECT "Fetch Mbed TLS instead of using system-provided libs" OFF)
option(CHIAKI_LIB_OPENSSL_EXTERNAL_PROJECT "Use OpenSSL as CMake external project" OFF)
option(CHIAKI_CLI_ARGP_STANDALONE "Search for standalone argp lib for CLI" OFF)
tri_option(CHIAKI_USE_SYSTEM_JERASURE "Use system-provided jerasure instead of submodule" AUTO)
tri_option(CHIAKI_USE_SYSTEM_NANOPB "Use system-provided nanopb instead of submodule" AUTO)
option(CHIAKI_FETCH_DEPENDENCIES "Build the pinned libraries in cmake/Dependencies.cmake instead of finding installed ones" ON)
# Release build of the Mac app (scripts/release-macos.sh, docs/distribution/TSK-702): no
# dynamic library from Homebrew in Tetsu.app. speexdsp is the pinned static build of
# cmake/Dependencies.cmake, and OpenSSL must be a static libcrypto.a. The developer build
# (scripts/build-macos.sh) keeps this OFF and links Homebrew's dylibs.
if(APPLE AND NOT IOS)
	option(CHIAKI_MAC_STATIC_DEPS "Mac release: link speexdsp and OpenSSL statically, no Homebrew dylibs" OFF)
else()
	set(CHIAKI_MAC_STATIC_DEPS OFF CACHE BOOL "Mac release: link speexdsp and OpenSSL statically, no Homebrew dylibs" FORCE)
endif()

set(CHIAKI_VERSION_MAJOR 1)
set(CHIAKI_VERSION_MINOR 10)
set(CHIAKI_VERSION_PATCH 1)
set(CHIAKI_VERSION ${CHIAKI_VERSION_MAJOR}.${CHIAKI_VERSION_MINOR}.${CHIAKI_VERSION_PATCH})

set(CPACK_PACKAGE_NAME "chiaki-ng")
set(CPACK_PACKAGE_DESCRIPTION "Open Source PlayStation Remote Play client for macOS, iOS and iPadOS")
set(CPACK_PACKAGE_VERSION_MAJOR ${CHIAKI_VERSION_MAJOR})
set(CPACK_PACKAGE_VERSION_MINOR ${CHIAKI_VERSION_MINOR})
set(CPACK_PACKAGE_VERSION_PATCH ${CHIAKI_VERSION_PATCH})
include(CPack)

list(APPEND CMAKE_MODULE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/cmake")
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(IOS)
	# Generator check, OpenSSL from scripts/build-openssl-ios.sh, host tools (docs/ipados/)
	include(ios/ChiakiIOS)
endif()

if(CHIAKI_USE_SYSTEM_JERASURE)
	if(CHIAKI_USE_SYSTEM_JERASURE STREQUAL AUTO)
		find_package(Jerasure QUIET)
		set(CHIAKI_USE_SYSTEM_JERASURE ${Jerasure_FOUND})
	else()
		find_package(Jerasure REQUIRED)
		set(CHIAKI_USE_SYSTEM_JERASURE ON)
	endif()
endif()

if(CHIAKI_ENABLE_MACOS_APP AND NOT CHIAKI_MAC_STATIC_DEPS)
	# speexdsp below comes from pkg-config
	find_package(PkgConfig REQUIRED)
endif()

if(CHIAKI_MAC_STATIC_DEPS)
	if(NOT CHIAKI_FETCH_DEPENDENCIES)
		message(FATAL_ERROR "CHIAKI_MAC_STATIC_DEPS needs CHIAKI_FETCH_DEPENDENCIES=ON (speexdsp, opus)")
	endif()
	# FindOpenSSL (lib/CMakeLists.txt) then looks for libcrypto.a, not the dylib
	set(OPENSSL_USE_STATIC_LIBS TRUE)
	if(DEFINED OPENSSL_CRYPTO_LIBRARY AND NOT OPENSSL_CRYPTO_LIBRARY MATCHES "\\.a$")
		message(FATAL_ERROR "CHIAKI_MAC_STATIC_DEPS needs a static OpenSSL: OPENSSL_CRYPTO_LIBRARY is "
			"\"${OPENSSL_CRYPTO_LIBRARY}\", not a .a file")
	endif()
endif()

if(CHIAKI_ENABLE_SPEEX AND (IOS OR CHIAKI_MAC_STATIC_DEPS))
	# iOS has no Homebrew, and the Mac release must not use it: cmake/Dependencies.cmake builds
	# the pinned speexdsp (target SpeexDSP::SpeexDSP). Contract CON-602 of docs/ipados/README.md.
	if(NOT CHIAKI_FETCH_DEPENDENCIES)
		message(FATAL_ERROR "iOS builds need CHIAKI_FETCH_DEPENDENCIES=ON (speexdsp, opus)")
	endif()
	set(CHIAKI_ENABLE_SPEEX ON)
	message(STATUS "Speex DSP built from source, static (cmake/Dependencies.cmake)")
elseif(CHIAKI_ENABLE_SPEEX)
	set(SpeexDSP_FOUND FALSE)
	find_package(SpeexDSP QUIET)
	pkg_check_modules(SpeexDSP speexdsp IMPORTED_TARGET)
	if(SpeexDSP_FOUND)
		set(CHIAKI_ENABLE_SPEEX ON)
		message(STATUS "Speex DSP found echo cancelling and noise suppression enabled")
	else()
		set(CHIAKI_ENABLE_SPEEX OFF)
		message(STATUS "Speex DSP not found echo cancelling and noise suppression disabled")
	endif()
endif()

find_package(PythonInterp 3 REQUIRED) # Make sure nanopb doesn't find Python 2.7 because Python 2 should just die.

if(CHIAKI_USE_SYSTEM_NANOPB)
	if(CHIAKI_USE_SYSTEM_NANOPB STREQUAL AUTO)
		find_package(Nanopb QUIET)
		set(CHIAKI_USE_SYSTEM_NANOPB ${Nanopb_FOUND})
	else()
		find_package(Nanopb REQUIRED)
		set(CHIAKI_USE_SYSTEM_NANOPB ON)
	endif()
endif()

if(CHIAKI_LIB_OPENSSL_EXTERNAL_PROJECT)
	include(OpenSSLExternalProject)
endif()

add_subdirectory(third-party)

add_definitions(-DCHIAKI_VERSION_MAJOR=${CHIAKI_VERSION_MAJOR} -DCHIAKI_VERSION_MINOR=${CHIAKI_VERSION_MINOR} -DCHIAKI_VERSION_PATCH=${CHIAKI_VERSION_PATCH} -DCHIAKI_VERSION=\"${CHIAKI_VERSION}\")

if(CHIAKI_LIB_ENABLE_MBEDTLS)
	add_definitions(-DCHIAKI_LIB_ENABLE_MBEDTLS)
	if(CHIAKI_LIB_MBEDTLS_EXTERNAL_PROJECT)
		set(FETCHCONTENT_QUIET CACHE BOOL FALSE)
		include(FetchContent)
		set(ENABLE_TESTING CACHE INTERNAL OFF)
		set(ENABLE_PROGRAMS CACHE INTERNAL OFF)
		set(USE_SHARED_MBEDTLS_LIBRARY CACHE INTERNAL OFF)
		FetchContent_Declare(
			mbedtls
			GIT_REPOSITORY https://github.com/Mbed-TLS/mbedtls.git
			GIT_TAG 8b3f26a5ac38d4fdccbc5c5366229f3e01dafcc0 # v2.28.0
			GIT_PROGRESS TRUE
		)
		FetchContent_MakeAvailable(mbedtls)
	endif()
endif()

if(CHIAKI_FETCH_DEPENDENCIES)
	include(Dependencies)
endif()

add_subdirectory(lib)

if(CHIAKI_ENABLE_CLI)
	add_subdirectory(cli)
endif()

if(CHIAKI_ENABLE_TESTS)
	enable_testing()
	add_subdirectory(test)
endif()

if(CHIAKI_ENABLE_MACOS_APP)
	# CMake builds Swift only with the Ninja generators and the Xcode generator
	# (scripts/build-macos.sh uses Ninja by default and Xcode with -x)
	if(NOT CMAKE_GENERATOR MATCHES "^(Ninja|Xcode)")
		message(FATAL_ERROR "CHIAKI_ENABLE_MACOS_APP needs the Ninja generator (cmake -G Ninja) or the "
			"Xcode generator (cmake -G Xcode), not \"${CMAKE_GENERATOR}\". Use scripts/build-macos.sh "
			"(-x for Xcode), or set -DCHIAKI_ENABLE_MACOS_APP=OFF.")
	endif()
	enable_language(Swift)
	add_subdirectory(macos)
endif()

if(CHIAKI_ENABLE_IPADOS_APP)
	# The same folder as the Mac app: macos/CMakeLists.txt builds ChiakiPad.app on iOS
	if(NOT CMAKE_GENERATOR STREQUAL "Xcode")
		message(FATAL_ERROR "CHIAKI_ENABLE_IPADOS_APP needs the Xcode generator (scripts/build-ipados.sh)")
	endif()
	enable_language(Swift)
	add_subdirectory(macos)
endif()
