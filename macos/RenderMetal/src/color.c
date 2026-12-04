/*
 * Colour maths of the Metal renderer, without Metal: the YUV to R'G'B' matrix.
 *
 * The shader gives R'G'B' in the transfer of the frame (BT.709/BT.1886 for SDR, PQ or HLG
 * for HDR). It applies no transfer function: the CAMetalLayer colour space tells macOS how to
 * show the values (VD6).
 */

#include "metal_render_internal.h"

uint8_t chiaki_mtl_effective_matrix(const ChiakiVideoColor *c)
{
	switch(c->matrix_coefficients)
	{
		case 1:
		case 5:
		case 6:
		case 9:
			return c->matrix_coefficients;
		case 10: /* BT.2020 constant luminance: not used by the PS5, the NCL matrix is close */
			return 9;
		default:
			break;
	}
	if(c->transfer_characteristics == 16 || c->transfer_characteristics == 18 || c->color_primaries == 9)
		return 9;
	return 1;
}

static void matrix_kr_kb(uint8_t matrix, double *kr, double *kb)
{
	switch(matrix)
	{
		case 9:
			*kr = 0.2627;
			*kb = 0.0593;
			break;
		case 5:
		case 6:
			*kr = 0.299;
			*kb = 0.114;
			break;
		default:
			*kr = 0.2126;
			*kb = 0.0722;
			break;
	}
}

bool chiaki_mtl_yuv_convert_init(ChiakiMtlYuvConvert *out, const ChiakiVideoColor *c,
	unsigned bit_depth, uint32_t luma_width)
{
	/* code = n * to_code, n is the normalized texture value */
	double to_code;
	if(bit_depth == 8)
		to_code = 255.0;
	else if(bit_depth == 10)
		to_code = 65535.0 / 64.0; /* P010: the 10 bit code is in the high bits */
	else
		return false;

	const double d = (double)(1u << (bit_depth - 8));
	double y_off, y_range, c_off, c_range;
	if(c->full_range)
	{
		y_off = 0.0;
		y_range = (double)((1u << bit_depth) - 1);
		c_off = 128.0 * d;
		c_range = y_range;
	}
	else
	{
		y_off = 16.0 * d;
		y_range = 219.0 * d;
		c_off = 128.0 * d;
		c_range = 224.0 * d;
	}

	double kr, kb;
	matrix_kr_kb(chiaki_mtl_effective_matrix(c), &kr, &kb);
	const double kg = 1.0 - kr - kb;

	/* Y' = sy * n_y - oy, Pb = sc * n_cb - oc, Pr = sc * n_cr - oc */
	const double sy = to_code / y_range, oy = y_off / y_range;
	const double sc = to_code / c_range, oc = c_off / c_range;

	const double r_cr = 2.0 * (1.0 - kr);
	const double b_cb = 2.0 * (1.0 - kb);
	const double g_cb = 2.0 * kb * (1.0 - kb) / kg;
	const double g_cr = 2.0 * kr * (1.0 - kr) / kg;

	const double rows[3][4] = {
		{ sy, 0.0, r_cr * sc, -oy - r_cr * oc },
		{ sy, -g_cb * sc, -g_cr * sc, -oy + (g_cb + g_cr) * oc },
		{ sy, b_cb * sc, 0.0, -oy - b_cb * oc }
	};
	for(int i = 0; i < 3; i++)
		for(int j = 0; j < 4; j++)
			out->row[i][j] = (float)rows[i][j];

	/* Chroma siting "left" (H.273 chroma_sample_loc_type 0, the default of H.264 and H.265):
	 * a chroma sample sits on the even luma column. Shift the chroma coordinate by half a
	 * luma pixel. */
	out->chroma[0] = luma_width ? (float)(0.5 / (double)luma_width) : 0.0f;
	out->chroma[1] = 0.0f;
	out->chroma[2] = 0.0f;
	out->chroma[3] = 0.0f;
	return true;
}
