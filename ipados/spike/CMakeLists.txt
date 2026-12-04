# ChiakiSpike.app: the iPadOS spike of docs/ipados/S-spike.md (step 5).
#
# One SwiftUI text view with a log. It reads a profile exported by the Mac app from its
# Documents folder, starts one lib/ session with the VideoToolbox decoder, and counts the
# decoded frames. No discovery, registration, input or sound.
#
# Targets:
#   chiaki-spike-shim  static C library, Shim/ (the lib/ calls; Swift sees only spike_session.h)
#   ChiakiSpike        the app bundle, Sources/
#
# Built by scripts/build-ipados.sh (Xcode generator, iOS only).

set(CHIAKI_SPIKE_BUNDLE_ID "com.chiaki.ChiakiSpike" CACHE STRING
	"Bundle identifier of ChiakiSpike.app (change it if Xcode says it is not available to your team)")

# The root CMakeLists.txt adds -DCHIAKI_VERSION="x.y.z" for every target; swiftc rejects a
# -D with a value.
set_property(DIRECTORY PROPERTY COMPILE_DEFINITIONS "")

add_library(chiaki-spike-shim STATIC Shim/spike_session.c Shim/include/spike_session.h)
target_include_directories(chiaki-spike-shim PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/Shim/include")
target_link_libraries(chiaki-spike-shim PUBLIC chiaki-lib)
target_compile_options(chiaki-spike-shim PRIVATE -Wall)

file(GLOB CHIAKI_SPIKE_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/Sources/*.swift")
add_executable(ChiakiSpike MACOSX_BUNDLE ${CHIAKI_SPIKE_SOURCES})
target_link_libraries(ChiakiSpike PRIVATE chiaki-spike-shim)
set_target_properties(ChiakiSpike PROPERTIES
	OUTPUT_NAME ChiakiSpike
	MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
	MACOSX_BUNDLE_BUNDLE_NAME ChiakiSpike
	MACOSX_BUNDLE_GUI_IDENTIFIER "${CHIAKI_SPIKE_BUNDLE_ID}"
	MACOSX_BUNDLE_BUNDLE_VERSION ${CHIAKI_VERSION}
	MACOSX_BUNDLE_SHORT_VERSION_STRING ${CHIAKI_VERSION}
	XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "${CHIAKI_SPIKE_BUNDLE_ID}"
	XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "2"
	XCODE_ATTRIBUTE_SWIFT_INCLUDE_PATHS "${CMAKE_CURRENT_SOURCE_DIR}/Shim/include"
	# Swift 6 through the Xcode setting: Swift_LANGUAGE_VERSION puts -swift-version into
	# OTHER_SWIFT_FLAGS next to SWIFT_VERSION = 4.0, and Xcode warns about the mismatch.
	XCODE_ATTRIBUTE_SWIFT_VERSION 6.0
	XCODE_ATTRIBUTE_SWIFT_STRICT_CONCURRENCY complete
	XCODE_GENERATE_SCHEME ON)
