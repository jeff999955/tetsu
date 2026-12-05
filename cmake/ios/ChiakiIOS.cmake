# iOS and iPadOS settings of the root build (docs/ipados/, task TSK-601; contract CON-601 and CON-602).
#
# The root CMakeLists.txt includes this file when CMAKE_SYSTEM_NAME is iOS, before any
# library. scripts/build-ipados.sh configures such a build:
#   -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64
#   -DCMAKE_OSX_SYSROOT=iphoneos|iphonesimulator
#
# What it does:
#   - checks the generator (Xcode) and the architecture (arm64 only);
#   - sets CHIAKI_IOS_SDK to iphoneos or iphonesimulator, from CMAKE_OSX_SYSROOT;
#   - points FindOpenSSL at the static OpenSSL of scripts/build-openssl-ios.sh for that SDK;
#   - finds protoc on the Mac (host tool), not in the iOS SDK.
#
# One build folder targets one SDK: the OpenSSL path depends on it. Do not switch the
# Xcode destination between a device and the Simulator in one build folder.

if(NOT CMAKE_GENERATOR STREQUAL "Xcode")
	message(FATAL_ERROR "iOS builds need the Xcode generator (scripts/build-ipados.sh)")
endif()
if(NOT CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
	message(FATAL_ERROR "iOS builds are arm64 only: set CMAKE_OSX_ARCHITECTURES=arm64 "
		"(now \"${CMAKE_OSX_ARCHITECTURES}\")")
endif()

if(CMAKE_OSX_SYSROOT MATCHES "[Ss]imulator")
	set(CHIAKI_IOS_SDK iphonesimulator)
else()
	set(CHIAKI_IOS_SDK iphoneos)
endif()
message(STATUS "iOS build for ${CHIAKI_IOS_SDK} (arm64, minimum ${CMAKE_OSX_DEPLOYMENT_TARGET})")

# ---------------------------------------------------------------------------------------
# OpenSSL: the pinned static build of scripts/build-openssl-ios.sh
# ---------------------------------------------------------------------------------------

# The version comes from the script, so it is written in one place only
file(STRINGS "${CMAKE_SOURCE_DIR}/scripts/build-openssl-ios.sh" _chiaki_ios_ossl_line
	REGEX "^OPENSSL_VERSION=\"[0-9.]+\"$")
string(REGEX REPLACE "^OPENSSL_VERSION=\"([0-9.]+)\"$" "\\1" CHIAKI_IOS_OPENSSL_VERSION "${_chiaki_ios_ossl_line}")
if(NOT CHIAKI_IOS_OPENSSL_VERSION)
	message(FATAL_ERROR "OPENSSL_VERSION not found in scripts/build-openssl-ios.sh")
endif()

if(DEFINED ENV{CHIAKI_DEPS_DIR})
	set(_chiaki_ios_deps "$ENV{CHIAKI_DEPS_DIR}")
else()
	set(_chiaki_ios_deps "$ENV{HOME}/.cache/chiaki-deps")
endif()
set(CHIAKI_IOS_OPENSSL_DIR "${_chiaki_ios_deps}/openssl-${CHIAKI_IOS_OPENSSL_VERSION}-${CHIAKI_IOS_SDK}"
	CACHE PATH "Static OpenSSL for this iOS SDK (scripts/build-openssl-ios.sh)")

if(NOT CHIAKI_LIB_ENABLE_MBEDTLS)
	if(NOT EXISTS "${CHIAKI_IOS_OPENSSL_DIR}/lib/libcrypto.a")
		message(FATAL_ERROR "OpenSSL for ${CHIAKI_IOS_SDK} is missing: ${CHIAKI_IOS_OPENSSL_DIR}. "
			"Run scripts/build-openssl-ios.sh first.")
	endif()
	# Exact paths: FindOpenSSL then does not search (the iOS find root path would hide them)
	set(OPENSSL_ROOT_DIR "${CHIAKI_IOS_OPENSSL_DIR}" CACHE PATH "" FORCE)
	set(OPENSSL_INCLUDE_DIR "${CHIAKI_IOS_OPENSSL_DIR}/include" CACHE PATH "" FORCE)
	set(OPENSSL_CRYPTO_LIBRARY "${CHIAKI_IOS_OPENSSL_DIR}/lib/libcrypto.a" CACHE FILEPATH "" FORCE)
	set(OPENSSL_SSL_LIBRARY "${CHIAKI_IOS_OPENSSL_DIR}/lib/libssl.a" CACHE FILEPATH "" FORCE)
	set(OPENSSL_USE_STATIC_LIBS TRUE)
endif()

# ---------------------------------------------------------------------------------------
# Host tools: protoc runs on the Mac
# ---------------------------------------------------------------------------------------

# lib/protobuf and third-party/nanopb call find_program(protoc). In an iOS build the find
# root path is the SDK; look on the Mac instead and cache the result for both.
find_program(PROTOC protoc NO_CMAKE_FIND_ROOT_PATH)
if(NOT PROTOC)
	message(FATAL_ERROR "protoc not found on the Mac (brew install protobuf)")
endif()
set(nanopb_PROTOC_PATH "${PROTOC}" CACHE FILEPATH "protoc for nanopb (host tool)")
