# Libraries the fork builds itself from pinned sources (HANDOVER Step 3, no vcpkg).
#
# Each library is a pinned release archive with its SHA-256. CPM.cmake fetches it at
# configure time and builds it as part of this project, statically, with the same
# compiler, deployment target and (later) iOS toolchain as chiaki itself.
#
# Set CPM_SOURCE_CACHE (environment or cache variable) to share downloads between build
# folders; scripts/build-macos.sh uses ~/.cache/CPM.
#
# To update a library: change VERSION and URL, then put the new archive's
# `shasum -a 256` in URL_HASH.

include("${CMAKE_CURRENT_LIST_DIR}/CPM.cmake")

# A function, so that variables set for one library don't leak into the rest of the build
function(chiaki_setup_dependencies)
	set(BUILD_SHARED_LIBS OFF)
	# A configure check must not find a function that the SDK has but the deployment target
	# lacks; otherwise the binary needs a newer OS than CMAKE_OSX_DEPLOYMENT_TARGET says.
	# Seen with libevent and pipe2 at a macOS 15 target; it matters again for iOS.
	string(APPEND CMAKE_REQUIRED_FLAGS " -Werror=unguarded-availability -Werror=unguarded-availability-new")

	if(CHIAKI_LIB_ENABLE_OPUS)
		CPMAddPackage(
			NAME opus
			VERSION 1.6.1
			URL https://downloads.xiph.org/releases/opus/opus-1.6.1.tar.gz
			URL_HASH SHA256=6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1
			EXCLUDE_FROM_ALL YES
			SYSTEM YES
			OPTIONS
				"OPUS_BUILD_TESTING OFF"
				"OPUS_BUILD_PROGRAMS OFF"
				"OPUS_INSTALL_PKG_CONFIG_MODULE OFF"
				"OPUS_INSTALL_CMAKE_CONFIG_MODULE OFF"
		)
		# chiaki includes <opus/opus.h>; opus's build tree has the header at <opus.h>
		set(bridge "${CMAKE_BINARY_DIR}/_deps/opus-prefix-include")
		file(MAKE_DIRECTORY "${bridge}")
		if(NOT EXISTS "${bridge}/opus")
			file(CREATE_LINK "${opus_SOURCE_DIR}/include" "${bridge}/opus" SYMBOLIC)
		endif()
		target_include_directories(opus SYSTEM INTERFACE "$<BUILD_INTERFACE:${bridge}>")
	endif()

	# libevent 2.1 declares CMake 3.1 as its minimum, which CMake 4 no longer accepts
	set(CMAKE_POLICY_VERSION_MINIMUM 3.5)
	CPMAddPackage(
		NAME libevent
		VERSION 2.1.13
		URL https://github.com/libevent/libevent/releases/download/release-2.1.13-stable/libevent-2.1.13-stable.tar.gz
		URL_HASH SHA256=f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c
		EXCLUDE_FROM_ALL YES
		SYSTEM YES
		OPTIONS
			"EVENT__LIBRARY_TYPE STATIC"
			"EVENT__DISABLE_OPENSSL ON"
			"EVENT__DISABLE_MBEDTLS ON"
			"EVENT__DISABLE_TESTS ON"
			"EVENT__DISABLE_REGRESS ON"
			"EVENT__DISABLE_SAMPLES ON"
			"EVENT__DISABLE_BENCHMARK ON"
	)
endfunction()

chiaki_setup_dependencies()
