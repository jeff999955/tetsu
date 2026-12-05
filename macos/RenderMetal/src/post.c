/*
 * Post-processing values of the Metal renderer (task TSK-405), without Metal: the deband values,
 * the colour adjustment matrix and the uniforms of the shader (shaders/chiaki_metal.metal).
 *
 * The colour adjustment is folded into the YUV to R'G'B' matrix, so it costs nothing in the
 * shader; only a gamma other than 1 adds a pow. It works on the decoded signal, as
 * libplacebo's pl_color_repr_decode and pl_shader_decode_color do.
 *
 * The deband follows libplacebo's pl_shader_deband and its use in the libplacebo renderer
 * (libplacebo 7.360, LGPL-2.1). The units are libplacebo's: threshold and grain are divided
 * by 1000 to give normalized texture values, the radius is in plane texels, and the grain of
 * HDR frames is scaled by 203 / (peak in cd/m^2).
 */

#include "metal_render_internal.h"

#include <math.h>

/* libplacebo's pl_deband_default_params */
#define DEBAND_DEFAULT_ITERATIONS 1
#define DEBAND_DEFAULT_THRESHOLD 3.0f
#define DEBAND_DEFAULT_RADIUS 16.0f
#define DEBAND_DEFAULT_GRAIN 4.0f

/* More iterations do nothing visible (libplacebo: "high numbers (>4) are practically
 * useless") and cost four texture reads each. */
#define DEBAND_MAX_ITERATIONS 16

/* PL_COLOR_SDR_WHITE: cd/m^2 of SDR white */
#define SDR_WHITE_NITS 203.0

static float non_negative(float v)
{
	return isfinite(v) && v > 0.0f ? v : 0.0f;
}

void chiaki_mtl_deband_values(const ChiakiMtlRenderParams *p, ChiakiMtlDebandValues *out)
{
	out->iterations = 0;
	out->threshold = out->radius = out->grain = 0.0f;
	if(!p || !p->deband_enabled)
		return;
	if(p->deband_preset == CHIAKI_MTL_DEBAND_PRESET_DEFAULT)
	{
		out->iterations = DEBAND_DEFAULT_ITERATIONS;
		out->threshold = DEBAND_DEFAULT_THRESHOLD;
		out->radius = DEBAND_DEFAULT_RADIUS;
		out->grain = DEBAND_DEFAULT_GRAIN;
		return;
	}
	int32_t it = p->deband_iterations;
	out->iterations = it < 0 ? 0 : it > DEBAND_MAX_ITERATIONS ? DEBAND_MAX_ITERATIONS : it;
	out->threshold = non_negative(p->deband_threshold);
	out->radius = non_negative(p->deband_radius);
	out->grain = non_negative(p->deband_grain);
}

bool chiaki_mtl_deband_active(const ChiakiMtlRenderParams *p)
{
	ChiakiMtlDebandValues v;
	chiaki_mtl_deband_values(p, &v);
	return v.iterations > 0 || v.grain > 0.0f;
}

/* The peak of an HDR frame in cd/m^2, as libplacebo assumes it without peak detection. */
static double hdr_peak_nits(const ChiakiVideoColor *c)
{
	if(c->has_hdr_metadata && c->hdr_metadata.max_display_mastering_luminance)
		return c->hdr_metadata.max_display_mastering_luminance / 10000.0; /* units of 0.0001 cd/m^2 */
	return c->transfer_characteristics == 18 ? 1000.0 : 10000.0;
}

/* ------------------------------------------------------------------------------------------
 * Colour adjustment
 * ------------------------------------------------------------------------------------------ */

static void mat3_mul(const double a[9], const double b[9], double out[9])
{
	double r[9];
	for(int i = 0; i < 3; i++)
		for(int j = 0; j < 3; j++)
			r[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j];
	for(int i = 0; i < 9; i++)
		out[i] = r[i];
}

static bool mat3_invert(const double a[9], double out[9])
{
	const double c00 = a[4] * a[8] - a[5] * a[7];
	const double c01 = a[5] * a[6] - a[3] * a[8];
	const double c02 = a[3] * a[7] - a[4] * a[6];
	const double det = a[0] * c00 + a[1] * c01 + a[2] * c02;
	if(fabs(det) < 1e-12)
		return false;
	const double r[9] = {
		c00, a[2] * a[7] - a[1] * a[8], a[1] * a[5] - a[2] * a[4],
		c01, a[0] * a[8] - a[2] * a[6], a[2] * a[3] - a[0] * a[5],
		c02, a[1] * a[6] - a[0] * a[7], a[0] * a[4] - a[1] * a[3] };
	for(int i = 0; i < 9; i++)
		out[i] = r[i] / det;
	return true;
}

static void mat3_identity(double m[9])
{
	for(int i = 0; i < 9; i++)
		m[i] = i % 4 == 0 ? 1.0 : 0.0;
}

/* libplacebo's pl_daylight_from_temp: the CIE daylight locus */
static void daylight_from_temp(double temp, double *x, double *y)
{
	temp = temp > 25000.0 ? 25000.0 : temp < 1000.0 ? 1000.0 : temp;
	const double ti = 1000.0 / temp, ti2 = ti * ti, ti3 = ti2 * ti;
	if(temp > 7000.0)
		*x = -2.0064 * ti3 + 1.9018 * ti2 + 0.24748 * ti + 0.23704;
	else
		*x = -4.607 * ti3 + 2.9678 * ti2 + 0.09911 * ti + 0.244063;
	*y = -3.0 * *x * *x + 2.87 * *x - 0.275;
}

/* libplacebo's pl_blackbody_from_temp: the Planckian locus (Kim et al.) */
static void blackbody_from_temp(double temp, double *x, double *y)
{
	temp = temp > 25000.0 ? 25000.0 : temp < 1667.0 ? 1667.0 : temp;
	const double ti = 1000.0 / temp, ti2 = ti * ti, ti3 = ti2 * ti;
	if(temp > 4000.0)
		*x = -3.0258469 * ti3 + 2.1070379 * ti2 + 0.2226347 * ti + 0.24039;
	else
		*x = -0.2661239 * ti3 - 0.234358 * ti2 + 0.8776956 * ti + 0.17991;
	const double x1 = *x, x2 = x1 * x1, x3 = x2 * x1;
	if(temp > 4000.0)
		*y = 3.081758 * x3 - 5.8733867 * x2 + 3.75112997 * x1 - 0.37001483;
	else if(temp > 2222.0)
		*y = -0.9549476 * x3 - 1.37418593 * x2 + 2.09137015 * x1 - 0.16748867;
	else
		*y = -1.1063814 * x3 - 1.3481102 * x2 + 2.18555832 * x1 - 0.20219683;
}

/* libplacebo's pl_white_from_temp: daylight above 4000 K, blending into the blackbody below */
static void white_from_temp(double temp, double *x, double *y)
{
	double bx, by, dx, dy;
	blackbody_from_temp(temp, &bx, &by);
	daylight_from_temp(temp, &dx, &dy);
	double k = (temp - 2500.0) / 1500.0;
	k = k < 0.0 ? 0.0 : k > 1.0 ? 1.0 : k;
	*x = k * dx + (1.0 - k) * bx;
	*y = k * dy + (1.0 - k) * by;
}

/* The R'G'B' matrix of a white point change from 6500 K to 6500 + 3500 * t K. As libplacebo's
 * pl_get_adaptation_matrix: a CAT16 von Kries adaptation in XYZ, expressed in BT.709 RGB
 * (whatever the frame's primaries), applied to the R'G'B' signal. Checked against
 * pl_color_repr_decode of libplacebo 7.360. */
static void temperature_matrix(double t, double out[9])
{
	mat3_identity(out);
	if(t == 0.0)
		return;
	static const double cat16[9] = {
		0.401288, 0.650173, -0.051461,
		-0.250268, 1.204414, 0.045854,
		-0.002079, 0.048952, 0.953127 };
	double cat16_inv[9];
	if(!mat3_invert(cat16, cat16_inv))
		return;
	double xs, ys, xd, yd;
	white_from_temp(6500.0, &xs, &ys);
	white_from_temp(6500.0 + 3500.0 * t, &xd, &yd);
	const double ws[3] = { xs / ys, 1.0, (1.0 - xs - ys) / ys };
	const double wd[3] = { xd / yd, 1.0, (1.0 - xd - yd) / yd };
	double scale[9] = { 0 };
	for(int i = 0; i < 3; i++)
	{
		const double ls = cat16[i * 3] * ws[0] + cat16[i * 3 + 1] * ws[1] + cat16[i * 3 + 2] * ws[2];
		const double ld = cat16[i * 3] * wd[0] + cat16[i * 3 + 1] * wd[1] + cat16[i * 3 + 2] * wd[2];
		scale[i * 4] = ld / ls;
	}
	/* chiaki_mtl_rgb_to_xyz gives the columns (primary i at m[i * 3 .. i * 3 + 2]) */
	double cols[9], rgb_to_xyz[9], xyz_to_rgb[9];
	chiaki_mtl_rgb_to_xyz(false, cols);
	for(int r = 0; r < 3; r++)
		for(int c = 0; c < 3; c++)
			rgb_to_xyz[r * 3 + c] = cols[c * 3 + r];
	if(!mat3_invert(rgb_to_xyz, xyz_to_rgb))
		return;
	double m[9];
	mat3_mul(scale, cat16, m);
	mat3_mul(cat16_inv, m, m);
	mat3_mul(m, rgb_to_xyz, m);
	mat3_mul(xyz_to_rgb, m, out);
}

static double finite_or(float v, double def)
{
	return isfinite(v) ? (double)v : def;
}

void chiaki_mtl_color_adjust(const ChiakiMtlRenderParams *p, const ChiakiVideoColor *c,
	double m[9], double b[3], float *inv_gamma)
{
	mat3_identity(m);
	b[0] = b[1] = b[2] = 0.0;
	*inv_gamma = 1.0f;
	if(!p || !p->color_adjustment_enabled)
		return;

	const double brightness = finite_or(p->brightness, 0.0);
	const double contrast = finite_or(p->contrast, 1.0);
	const double saturation = finite_or(p->saturation, 1.0);
	const double hue = finite_or(p->hue, 0.0);
	const double gamma = finite_or(p->gamma, 1.0);
	const double temperature = finite_or(p->temperature, 0.0);

	/* Y'PbPr to R'G'B' (M) and back, for the frame's matrix */
	double kr, kb;
	switch(chiaki_mtl_effective_matrix(c))
	{
		case 9: kr = 0.2627; kb = 0.0593; break;
		case 5:
		case 6: kr = 0.299; kb = 0.114; break;
		default: kr = 0.2126; kb = 0.0722; break;
	}
	const double kg = 1.0 - kr - kb;
	const double to_rgb[9] = {
		1.0, 0.0, 2.0 * (1.0 - kr),
		1.0, -2.0 * kb * (1.0 - kb) / kg, -2.0 * kr * (1.0 - kr) / kg,
		1.0, 2.0 * (1.0 - kb), 0.0 };
	const double to_ypbpr[9] = {
		kr, kg, kb,
		-kr / (2.0 * (1.0 - kb)), -kg / (2.0 * (1.0 - kb)), 0.5,
		0.5, -kg / (2.0 * (1.0 - kr)), -kb / (2.0 * (1.0 - kr)) };

	/* libplacebo: rotate the [U, V] columns by the hue and scale them by the saturation */
	const double hc = saturation * cos(hue), hs = saturation * sin(hue);
	const double huesat[9] = {
		1.0, 0.0, 0.0,
		0.0, hc, hs,
		0.0, -hs, hc };

	double temp[9];
	temperature_matrix(temperature, temp);

	double a[9];
	mat3_mul(huesat, to_ypbpr, a);
	mat3_mul(to_rgb, a, a);
	mat3_mul(temp, a, a);
	for(int i = 0; i < 9; i++)
		m[i] = contrast * a[i];
	b[0] = b[1] = b[2] = brightness;
	*inv_gamma = gamma > 1e-6 ? (float)(1.0 / gamma) : 1e6f;
}

void chiaki_mtl_post_init(ChiakiMtlYuvConvert *conv, const ChiakiMtlRenderParams *p,
	const ChiakiVideoColor *c, unsigned bit_depth, uint32_t seed)
{
	conv->chroma[2] = 1.0f;
	conv->chroma[3] = (float)(seed & 0xffffu);
	for(int i = 0; i < 4; i++)
		conv->deband[i] = conv->neutral[i] = 0.0f;

	if(p && p->color_adjustment_enabled)
	{
		double m[9], b[3];
		float inv_gamma;
		chiaki_mtl_color_adjust(p, c, m, b, &inv_gamma);
		float rows[3][4];
		for(int i = 0; i < 3; i++)
			for(int j = 0; j < 4; j++)
			{
				double v = j == 3 ? b[i] : 0.0;
				for(int k = 0; k < 3; k++)
					v += m[i * 3 + k] * conv->row[k][j];
				rows[i][j] = (float)v;
			}
		for(int i = 0; i < 3; i++)
			for(int j = 0; j < 4; j++)
				conv->row[i][j] = rows[i][j];
		conv->chroma[2] = inv_gamma;
	}

	ChiakiMtlDebandValues v;
	chiaki_mtl_deband_values(p, &v);
	if(v.iterations <= 0 && v.grain <= 0.0f)
		return;

	double grain = v.grain / 1000.0;
	if(chiaki_mtl_output_is_hdr(chiaki_mtl_output_kind(c)))
	{
		/* libplacebo: "even a small amount of grain can result in a very big change to the
		 * brightness level" of HDR; its renderer scales the grain down by the peak. */
		const double peak = hdr_peak_nits(c);
		if(peak > SDR_WHITE_NITS)
			grain *= SDR_WHITE_NITS / peak;
	}
	conv->deband[0] = (float)v.iterations;
	conv->deband[1] = v.threshold / 1000.0f;
	conv->deband[2] = v.radius;
	conv->deband[3] = (float)grain;

	/* Grain neutral: the texture values of black (Y) and of no colour (Cb, Cr) */
	const double to_code = bit_depth == 10 ? 65535.0 / 64.0 : 255.0;
	const double d = bit_depth == 10 ? 4.0 : 1.0;
	conv->neutral[0] = c->full_range ? 0.0f : (float)(16.0 * d / to_code);
	conv->neutral[1] = conv->neutral[2] = (float)(128.0 * d / to_code);
}
