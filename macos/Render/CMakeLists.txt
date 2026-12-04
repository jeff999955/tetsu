# CChiakiRender: the Qt-free libplacebo renderer (contract C4).
# W0 wrote this file; task R owns it.

file(GLOB CHIAKI_RENDER_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/*.c")

add_library(CChiakiRender STATIC ${CHIAKI_RENDER_SOURCES})
target_include_directories(CChiakiRender PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(CChiakiRender PUBLIC chiaki-lib PkgConfig::LIBPLACEBO FFMPEG::avcodec FFMPEG::avutil FFMPEG::avformat)

# libplacebo renders through Vulkan; MoltenVK is found by the Vulkan loader at run time.
find_library(CHIAKI_RENDER_VULKAN_LOADER NAMES vulkan.1 vulkan)
if(CHIAKI_RENDER_VULKAN_LOADER)
	target_link_libraries(CChiakiRender PUBLIC "${CHIAKI_RENDER_VULKAN_LOADER}")
else()
	message(FATAL_ERROR "Vulkan loader not found (brew install vulkan-loader molten-vk)")
endif()

# Offscreen test (task R8): headless Vulkan device, NV12 colour bars, pixel read-back.
# build-macos.sh does not run CTest; run: ctest --test-dir <build> -R chiaki-render-test
add_executable(chiaki-render-test tests/render_offscreen_test.c)
target_include_directories(chiaki-render-test PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
target_link_libraries(chiaki-render-test PRIVATE CChiakiRender)
add_test(NAME chiaki-render-test
	COMMAND chiaki-render-test "${CMAKE_CURRENT_SOURCE_DIR}/shaders")
