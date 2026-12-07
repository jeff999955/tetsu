// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

// TSK-901: Ctrl Login state 0x2 (PS5 on its user screen) and its quit reason.

#include <munit.h>

#include <chiaki/ctrl.h>
#include <chiaki/session.h>

#include <string.h>

static MunitResult test_login_state_not_ready(const MunitParameter params[], void *user)
{
	// The payload of a Ctrl Login message is one byte: the state.
	const uint8_t not_ready_payload[] = { 0x2 };
	const uint8_t success_payload[] = { 0x0 };
	const uint8_t pin_incorrect_payload[] = { 0x1 };
	munit_assert_true(chiaki_ctrl_login_state_is_not_ready(not_ready_payload[0]));
	munit_assert_false(chiaki_ctrl_login_state_is_not_ready(success_payload[0]));
	munit_assert_false(chiaki_ctrl_login_state_is_not_ready(pin_incorrect_payload[0]));

	// Only 0x2 means "not ready"
	unsigned int count = 0;
	for(unsigned int state = 0; state <= 0xff; state++)
		if(chiaki_ctrl_login_state_is_not_ready((uint8_t)state))
			count++;
	munit_assert_uint(count, ==, 1);
	return MUNIT_OK;
}

static MunitResult test_quit_reason_not_ready(const MunitParameter params[], void *user)
{
	munit_assert_string_equal(chiaki_quit_reason_string(CHIAKI_QUIT_REASON_CTRL_LOGIN_NOT_READY),
		"The PS5 did not start Remote Play. If it shows the user screen, select your user on the PS5, then connect again.");
	munit_assert_true(chiaki_quit_reason_is_error(CHIAKI_QUIT_REASON_CTRL_LOGIN_NOT_READY));
	// CON-901: added after the last value, so no existing value changes
	munit_assert_int(CHIAKI_QUIT_REASON_CTRL_LOGIN_NOT_READY, ==, CHIAKI_QUIT_REASON_PSN_REGIST_FAILED + 1);
	munit_assert_int(CHIAKI_QUIT_REASON_PSN_REGIST_FAILED, ==, 13);
	return MUNIT_OK;
}

MunitTest tests_ctrl_login[] = {
	{
		"/login_state_not_ready",
		test_login_state_not_ready,
		NULL,
		NULL,
		MUNIT_TEST_OPTION_NONE,
		NULL
	},
	{
		"/quit_reason_not_ready",
		test_quit_reason_not_ready,
		NULL,
		NULL,
		MUNIT_TEST_OPTION_NONE,
		NULL
	},
	{ NULL, NULL, NULL, NULL, MUNIT_TEST_OPTION_NONE, NULL }
};
