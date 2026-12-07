
add_library(munit "${CMAKE_CURRENT_SOURCE_DIR}/munit/munit.c")
target_include_directories(munit PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/munit")

set(CHIAKI_UNIT_SOURCES
				main.c
				http.c
				rpcrypt.c
				gkcrypt.c
				takion.c
				seqnum.c
				keystate.c
				feedback.c
				reorderqueue.c
				fec.c
				test_log.c
				test_log.h
				bitstream.c
				regist.c
				ctrl_login.c)

if(APPLE)
	# VideoToolbox decoder (docs/native-video/, task TSK-402 adds the tests)
	list(APPEND CHIAKI_UNIT_SOURCES vtdecoder.c)
endif()

add_executable(chiaki-unit ${CHIAKI_UNIT_SOURCES})
add_test(NAME unit COMMAND chiaki-unit)

target_link_libraries(chiaki-unit chiaki-lib munit)

if(IOS)
	# A plain executable, not an app bundle (the iOS default): the Simulator runs it with
	# `xcrun simctl spawn <device> chiaki-unit --no-fork` (scripts/build-ipados.sh -u).
	set_target_properties(chiaki-unit PROPERTIES MACOSX_BUNDLE OFF)
endif()
