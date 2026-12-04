/*
 * Post-processing values of the Metal renderer (task P), without Metal: the deband values and
 * the uniforms of the deband shader (shaders/chiaki_metal.metal, chiaki_mtl_deband).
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

void chiaki_mtl_post_init(ChiakiMtlYuvConvert *conv, const ChiakiMtlRenderParams *p,
	const ChiakiVideoColor *c, unsigned bit_depth, uint32_t seed)
{
	conv->chroma[2] = 1.0f;
	conv->chroma[3] = (float)(seed & 0xffffu);
	for(int i = 0; i < 4; i++)
		conv->deband[i] = conv->neutral[i] = 0.0f;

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
