# CChiakiMetalRender: the Metal renderer (docs/native-video/README.md, contract CON-403).
# TSK-401 wrote this file. Tasks TSK-403 and TSK-405 add files to src/, shaders/ and tests/ without editing it.
#
# - src/*.c and src/*.m build the static library (C plus one Objective-C file, DEC-410).
# - shaders/*.metal are the Metal shaders. They become resources of the app (see below).
# - tests/*.c build chiaki-metal-render-test (CTest). Its argument is the resource folder.
#
# Shaders. With the Metal Toolchain (xcrun metal), the shaders compile at build time into
# chiaki_metal.metallib. Without it, the .metal sources are copied instead, and the renderer
# compiles them at run time (MTLDevice newLibraryWithSource). Both go to the folder
# CHIAKI_METAL_RENDER_RESOURCE_DIR; macos/CMakeLists.txt copies its files into
# ChiakiMac.app/Contents/Resources/metal. The renderer looks for
#   <resources>/metal/chiaki_metal.metallib, else <resources>/metal/*.metal.
# Install the toolchain once with: xcodebuild -downloadComponent MetalToolchain

file(GLOB CHIAKI_METAL_RENDER_SOURCES CONFIGURE_DEPENDS
	"${CMAKE_CURRENT_SOURCE_DIR}/src/*.c"
	"${CMAKE_CURRENT_SOURCE_DIR}/src/*.m")
file(GLOB CHIAKI_METAL_RENDER_SHADERS CONFIGURE_DEPENDS
	"${CMAKE_CURRENT_SOURCE_DIR}/shaders/*.metal")
file(GLOB CHIAKI_METAL_RENDER_TEST_SOURCES CONFIGURE_DEPENDS
	"${CMAKE_CURRENT_SOURCE_DIR}/tests/*.c")

# The .m files compile as C with clang's -x objective-c and ARC, so no folder needs
# enable_language(OBJC). (Before Q1 removed gui/, enable_language here also claimed
# gui/src/macMicPermission.m and the configure step failed.)
set(_chiaki_metal_objc_sources ${CHIAKI_METAL_RENDER_SOURCES})
list(FILTER _chiaki_metal_objc_sources INCLUDE REGEX "\\.m$")
if(_chiaki_metal_objc_sources)
	set_source_files_properties(${_chiaki_metal_objc_sources} PROPERTIES
		LANGUAGE C
		COMPILE_OPTIONS "-x;objective-c;-fobjc-arc")
endif()

add_library(CChiakiMetalRender STATIC ${CHIAKI_METAL_RENDER_SOURCES})
target_include_directories(CChiakiMetalRender PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_include_directories(CChiakiMetalRender PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
target_link_libraries(CChiakiMetalRender PUBLIC
	chiaki-lib
	"-framework Foundation"
	"-framework CoreGraphics"
	"-framework QuartzCore"
	"-framework CoreVideo"
	"-framework Metal"
	"-framework MetalKit"
	"-framework MetalFX"
	"-framework MetalPerformanceShaders"
	"-framework VideoToolbox"
	"-framework CoreMedia")
if(IOS)
	# metal_render.m reads the EDR headroom of the screen (UIScreen) on iOS
	target_link_libraries(CChiakiMetalRender PUBLIC "-framework UIKit")
endif()

# ---------------------------------------------------------------------------------------
# Shader resources
# ---------------------------------------------------------------------------------------

set(CHIAKI_METAL_RENDER_RESOURCE_DIR "${CMAKE_CURRENT_BINARY_DIR}/resources")
set(CHIAKI_METAL_RENDER_RESOURCES "")

if(CHIAKI_METAL_RENDER_SHADERS)
	execute_process(COMMAND xcrun -sdk macosx metal --version
		RESULT_VARIABLE _chiaki_metal_result OUTPUT_QUIET ERROR_QUIET)
	if(_chiaki_metal_result EQUAL 0)
		set(_air_files "")
		foreach(shader ${CHIAKI_METAL_RENDER_SHADERS})
			get_filename_component(shader_name "${shader}" NAME_WE)
			set(air "${CMAKE_CURRENT_BINARY_DIR}/air/${shader_name}.air")
			add_custom_command(
				OUTPUT "${air}"
				COMMAND "${CMAKE_COMMAND}" -E make_directory "${CMAKE_CURRENT_BINARY_DIR}/air"
				COMMAND xcrun -sdk macosx metal -c "${shader}" -o "${air}"
					-I "${CMAKE_CURRENT_SOURCE_DIR}/shaders"
				DEPENDS "${shader}"
				COMMENT "Compiling Metal shader ${shader_name}.metal"
				VERBATIM)
			list(APPEND _air_files "${air}")
		endforeach()
		set(metallib "${CHIAKI_METAL_RENDER_RESOURCE_DIR}/chiaki_metal.metallib")
		add_custom_command(
			OUTPUT "${metallib}"
			COMMAND "${CMAKE_COMMAND}" -E make_directory "${CHIAKI_METAL_RENDER_RESOURCE_DIR}"
			COMMAND xcrun -sdk macosx metallib ${_air_files} -o "${metallib}"
			DEPENDS ${_air_files}
			COMMENT "Linking chiaki_metal.metallib"
			VERBATIM)
		list(APPEND CHIAKI_METAL_RENDER_RESOURCES "${metallib}")
	else()
		message(WARNING "Metal Toolchain not found (xcrun metal). The .metal shaders are copied "
			"into the app and compiled at run time. Install it with: "
			"xcodebuild -downloadComponent MetalToolchain")
		foreach(shader ${CHIAKI_METAL_RENDER_SHADERS})
			get_filename_component(shader_name "${shader}" NAME)
			set(out "${CHIAKI_METAL_RENDER_RESOURCE_DIR}/${shader_name}")
			add_custom_command(
				OUTPUT "${out}"
				COMMAND "${CMAKE_COMMAND}" -E make_directory "${CHIAKI_METAL_RENDER_RESOURCE_DIR}"
				COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${shader}" "${out}"
				DEPENDS "${shader}"
				COMMENT "Copying Metal shader ${shader_name}"
				VERBATIM)
			list(APPEND CHIAKI_METAL_RENDER_RESOURCES "${out}")
		endforeach()
	endif()
endif()

file(MAKE_DIRECTORY "${CHIAKI_METAL_RENDER_RESOURCE_DIR}")
add_custom_target(chiaki-metal-render-resources ALL DEPENDS ${CHIAKI_METAL_RENDER_RESOURCES})
add_dependencies(CChiakiMetalRender chiaki-metal-render-resources)

set(CHIAKI_METAL_RENDER_RESOURCE_DIR "${CHIAKI_METAL_RENDER_RESOURCE_DIR}" PARENT_SCOPE)
set(CHIAKI_METAL_RENDER_RESOURCES "${CHIAKI_METAL_RENDER_RESOURCES}" PARENT_SCOPE)

# ---------------------------------------------------------------------------------------
# chiaki-metal-render-test
# build-macos.sh does not run CTest; run: ctest --test-dir <build> -R chiaki-metal-render-test
# ---------------------------------------------------------------------------------------

if(CHIAKI_METAL_RENDER_TEST_SOURCES)
	add_executable(chiaki-metal-render-test ${CHIAKI_METAL_RENDER_TEST_SOURCES})
	target_include_directories(chiaki-metal-render-test PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
	target_link_libraries(chiaki-metal-render-test PRIVATE CChiakiMetalRender)
	add_test(NAME chiaki-metal-render-test
		COMMAND chiaki-metal-render-test "${CHIAKI_METAL_RENDER_RESOURCE_DIR}")
endif()
