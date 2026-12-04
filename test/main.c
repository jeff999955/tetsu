// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#include <munit.h>
#include <chiaki/config.h>

extern MunitTest tests_seq_num[];
extern MunitTest tests_key_state[];
extern MunitTest tests_feedback[];
extern MunitTest tests_reorder_queue[];
extern MunitTest tests_http[];
extern MunitTest tests_rpcrypt[];
extern MunitTest tests_gkcrypt[];
extern MunitTest tests_takion[];
extern MunitTest tests_fec[];
extern MunitTest tests_regist[];
extern MunitTest tests_bitstream[];
#if CHIAKI_LIB_ENABLE_FFMPEG_DECODER
extern MunitTest tests_ffmpegdecoder[];
#endif
#if defined(__APPLE__)
extern MunitTest tests_vtdecoder[];
#endif

static MunitSuite suites[] = {
	{
		"/seq_num",
		tests_seq_num,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/key_state",
		tests_key_state,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/feedback",
		tests_feedback,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/reorder_queue",
		tests_reorder_queue,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/http",
		tests_http,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/rpcrypt",
		tests_rpcrypt,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/gkcrypt",
		tests_gkcrypt,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/takion",
		tests_takion,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/fec",
		tests_fec,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/regist",
		tests_regist,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
	{
		"/bitstream",
		tests_bitstream,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
#if CHIAKI_LIB_ENABLE_FFMPEG_DECODER
	{
		"/ffmpegdecoder",
		tests_ffmpegdecoder,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
#endif
#if defined(__APPLE__)
	{
		"/vtdecoder",
		tests_vtdecoder,
		NULL,
		1,
		MUNIT_SUITE_OPTION_NONE
	},
#endif
	{ NULL, NULL, NULL, 0, MUNIT_SUITE_OPTION_NONE }
};

static const MunitSuite suite_main = {
	"/chiaki",
	NULL,
	suites,
	1,
	MUNIT_SUITE_OPTION_NONE
};

#if defined(__APPLE__)
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#endif

int main(int argc, char *argv[])
{
#if defined(__APPLE__)
	/*
	 * VideoToolbox does not work in a child that munit forks without exec
	 * (VTCompressionSessionCreate returns kVTInvalidSessionErr), so the /vtdecoder suite needs
	 * --no-fork (docs/native-video/README.md, D-4). munit has no per-suite fork option, so the
	 * runner adds --no-fork to every run on Apple. scripts/build-macos.sh already ran the
	 * whole suite with --no-fork, so the test oracle does not change.
	 */
	bool has_no_fork = false;
	for(int i = 1; i < argc; i++)
		if(strcmp(argv[i], "--no-fork") == 0)
			has_no_fork = true;
	if(!has_no_fork)
	{
		char **args = calloc((size_t)argc + 2, sizeof(char *));
		if(!args)
			return EXIT_FAILURE;
		args[0] = argv[0];
		args[1] = "--no-fork";
		for(int i = 1; i < argc; i++)
			args[i + 1] = argv[i];
		int r = munit_suite_main(&suite_main, NULL, argc + 1, args);
		free(args);
		return r;
	}
#endif
	return munit_suite_main(&suite_main, NULL, argc, argv);
}
