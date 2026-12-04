# Libraries the fork builds itself from pinned sources (PLAN Step 5 item 1, no vcpkg).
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
	# Seen with pipe2 at a macOS 15 target; it matters again for iOS.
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
endfunction()

chiaki_setup_dependencies()
