/*
 * Colour maths of the Metal renderer, without Metal: the YUV to R'G'B' matrix, the output
 * kind of a frame, the HDR10 SEI payloads and the RGB to XYZ matrix of the SDR colour space.
 *
 * The shader gives R'G'B' in the transfer of the frame (SDR: shown with the sRGB curve; PQ or HLG
 * for HDR). It applies no transfer function: the CAMetalLayer colour space tells macOS how to
 * show the values (DEC-406).
 */

#include "metal_render_internal.h"

#include <stdio.h>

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
	/* No post-processing (chiaki_mtl_post_init sets it) */
	out->chroma[2] = 1.0f;
	out->chroma[3] = 0.0f;
	for(int i = 0; i < 4; i++)
		out->deband[i] = out->neutral[i] = 0.0f;
	return true;
}

ChiakiMtlOutputKind chiaki_mtl_output_kind(const ChiakiVideoColor *c)
{
	if(c->transfer_characteristics == 16)
		return CHIAKI_MTL_OUTPUT_PQ;
	if(c->transfer_characteristics == 18)
		return CHIAKI_MTL_OUTPUT_HLG;
	return c->color_primaries == 9 ? CHIAKI_MTL_OUTPUT_SDR_2020 : CHIAKI_MTL_OUTPUT_SDR_709;
}

const char *chiaki_mtl_output_describe(ChiakiMtlOutputKind kind, bool has_hdr_metadata,
	float headroom_current, float headroom_potential, char *buf, size_t size)
{
	if(!buf || !size)
		return buf;
	const char *name = kind == CHIAKI_MTL_OUTPUT_PQ ? "HDR PQ (EDR)"
		: kind == CHIAKI_MTL_OUTPUT_HLG ? "HDR HLG (EDR)"
		: kind == CHIAKI_MTL_OUTPUT_SDR_2020 ? "SDR BT.2020" : "SDR BT.709";
	int n = snprintf(buf, size, "%s%s", name, has_hdr_metadata ? ", HDR10 metadata" : "");
	if(n < 0 || (size_t)n >= size || headroom_potential <= 0.0f)
		return buf;
	int m = snprintf(buf + n, size - (size_t)n, ", display EDR headroom %.2f (now %.2f)%s",
		headroom_potential, headroom_current,
		chiaki_mtl_output_is_hdr(kind) && headroom_potential <= 1.0f
			? ", no EDR on this display: the system tone maps to SDR" : "");
	(void)m;
	return buf;
}

static void put_be16(uint8_t *p, uint16_t v)
{
	p[0] = (uint8_t)(v >> 8);
	p[1] = (uint8_t)v;
}

static void put_be32(uint8_t *p, uint32_t v)
{
	p[0] = (uint8_t)(v >> 24);
	p[1] = (uint8_t)(v >> 16);
	p[2] = (uint8_t)(v >> 8);
	p[3] = (uint8_t)v;
}

void chiaki_mtl_hdr10_sei(const ChiakiVideoHdrMetadata *m, uint8_t mdcv[24], uint8_t clli[4])
{
	/* ChiakiVideoHdrMetadata stores R, G, B; the SEI stores G, B, R */
	static const int order[3] = { 1, 2, 0 };
	for(int i = 0; i < 3; i++)
	{
		put_be16(mdcv + i * 4, m->display_primaries_x[order[i]]);
		put_be16(mdcv + i * 4 + 2, m->display_primaries_y[order[i]]);
	}
	put_be16(mdcv + 12, m->white_point_x);
	put_be16(mdcv + 14, m->white_point_y);
	put_be32(mdcv + 16, m->max_display_mastering_luminance);
	put_be32(mdcv + 20, m->min_display_mastering_luminance);
	put_be16(clli, m->max_cll);
	put_be16(clli + 2, m->max_fall);
}

void chiaki_mtl_rgb_to_xyz(bool bt2020, double m[9])
{
	/* xy chromaticities of R, G, B and the D65 white */
	static const double p709[3][2] = { { 0.640, 0.330 }, { 0.300, 0.600 }, { 0.150, 0.060 } };
	static const double p2020[3][2] = { { 0.708, 0.292 }, { 0.170, 0.797 }, { 0.131, 0.046 } };
	const double (*p)[2] = bt2020 ? p2020 : p709;
	const double wx = 0.3127, wy = 0.3290;
	const double W[3] = { wx / wy, 1.0, (1.0 - wx - wy) / wy };

	/* Columns: XYZ of each primary with Y = 1, then scale so that R + G + B = white */
	double P[3][3]; /* P[row][primary] */
	for(int i = 0; i < 3; i++)
	{
		const double x = p[i][0], y = p[i][1];
		P[0][i] = x / y;
		P[1][i] = 1.0;
		P[2][i] = (1.0 - x - y) / y;
	}
	/* Solve P * S = W (Cramer's rule) */
	const double det = P[0][0] * (P[1][1] * P[2][2] - P[1][2] * P[2][1])
		- P[0][1] * (P[1][0] * P[2][2] - P[1][2] * P[2][0])
		+ P[0][2] * (P[1][0] * P[2][1] - P[1][1] * P[2][0]);
	double S[3];
	for(int k = 0; k < 3; k++)
	{
		double Q[3][3];
		for(int r = 0; r < 3; r++)
			for(int c = 0; c < 3; c++)
				Q[r][c] = c == k ? W[r] : P[r][c];
		S[k] = (Q[0][0] * (Q[1][1] * Q[2][2] - Q[1][2] * Q[2][1])
			- Q[0][1] * (Q[1][0] * Q[2][2] - Q[1][2] * Q[2][0])
			+ Q[0][2] * (Q[1][0] * Q[2][1] - Q[1][1] * Q[2][0])) / det;
	}
	for(int i = 0; i < 3; i++)
		for(int r = 0; r < 3; r++)
			m[i * 3 + r] = P[r][i] * S[i];
}
