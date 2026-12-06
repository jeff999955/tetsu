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

	# speexdsp for iOS (contract CON-602 of docs/ipados/README.md) and for the Mac release
	# (CHIAKI_MAC_STATIC_DEPS). The Mac developer build keeps Homebrew's through pkg-config
	# (root CMakeLists.txt). The release has no CMake build, so this
	# file builds the library from its sources: the same files and defines as its
	# configure with default options (floating point, smallft FFT, no SIMD).
	# Target: SpeexDSP::SpeexDSP, a static library; include <speex/speex_echo.h> etc.
	if(CHIAKI_ENABLE_SPEEX AND (IOS OR CHIAKI_MAC_STATIC_DEPS))
		CPMAddPackage(
			NAME speexdsp
			VERSION 1.2.1
			URL https://downloads.xiph.org/releases/speex/speexdsp-1.2.1.tar.gz
			URL_HASH SHA256=8c777343e4a6399569c72abc38a95b24db56882c83dbdb6c6424a5f4aeb54d3d
			DOWNLOAD_ONLY YES
		)
		# configure makes speexdsp_config_types.h from its .in file
		set(gen "${CMAKE_BINARY_DIR}/_deps/speexdsp-generated")
		file(MAKE_DIRECTORY "${gen}/speex")
		set(INCLUDE_STDINT "#include <stdint.h>")
		set(SIZE16 int16_t)
		set(USIZE16 uint16_t)
		set(SIZE32 int32_t)
		set(USIZE32 uint32_t)
		configure_file("${speexdsp_SOURCE_DIR}/include/speex/speexdsp_config_types.h.in"
			"${gen}/speex/speexdsp_config_types.h" @ONLY)

		set(src "${speexdsp_SOURCE_DIR}/libspeexdsp")
		add_library(speexdsp STATIC
			"${src}/preprocess.c" "${src}/jitter.c" "${src}/mdf.c" "${src}/fftwrap.c"
			"${src}/filterbank.c" "${src}/resample.c" "${src}/buffer.c" "${src}/scal.c"
			"${src}/smallft.c")
		target_compile_definitions(speexdsp PRIVATE FLOATING_POINT USE_SMALLFT EXPORT=)
		target_include_directories(speexdsp SYSTEM PUBLIC
			"$<BUILD_INTERFACE:${gen}>" "$<BUILD_INTERFACE:${speexdsp_SOURCE_DIR}/include>")
		target_include_directories(speexdsp PRIVATE "${gen}/speex")
		target_compile_options(speexdsp PRIVATE -w)
		add_library(SpeexDSP::SpeexDSP ALIAS speexdsp)
		if(CHIAKI_MAC_STATIC_DEPS)
			# macos/CMakeLists.txt links PkgConfig::SpeexDSP on the Mac: the same name, this library
			add_library(PkgConfig::SpeexDSP ALIAS speexdsp)
		endif()
	endif()
endfunction()

chiaki_setup_dependencies()
