/*
 * Geometry of the Metal renderer, without Metal: where the frame goes in the view (render
 * mode, zoom_factor), which part of it is visible, and which scaler draws it.
 *
 * The rules are those of the libplacebo renderer (macos/Render/src/render.c):
 * - normal: keep the aspect ratio, fit inside the view, centred;
 * - stretch: fill the view;
 * - zoom, zoom_factor not set (below 0): keep the aspect ratio, fill the view, crop;
 * - zoom, zoom_factor set: 2^zoom_factor view pixels per frame pixel, centred.
 */

#include "metal_render_internal.h"

#include <math.h>

void chiaki_mtl_dest_rect(ChiakiRenderMode mode, float zoom_factor, uint32_t src_w, uint32_t src_h,
	uint32_t view_w, uint32_t view_h, ChiakiMtlRect *out)
{
	const double sw = src_w, sh = src_h, vw = view_w, vh = view_h;
	double w = vw, h = vh;
	if(src_w && src_h && view_w && view_h)
	{
		switch(mode)
		{
			case CHIAKI_RENDER_MODE_STRETCH:
				break;
			case CHIAKI_RENDER_MODE_ZOOM:
				if(zoom_factor < 0.0f)
				{
					const double s = fmax(vw / sw, vh / sh);
					w = sw * s;
					h = sh * s;
				}
				else
				{
					const double z = pow(2.0, (double)zoom_factor);
					w = sw * z;
					h = sh * z;
				}
				break;
			case CHIAKI_RENDER_MODE_NORMAL:
			default:
			{
				const double s = fmin(vw / sw, vh / sh);
				w = sw * s;
				h = sh * s;
				break;
			}
		}
	}
	out->x = (vw - w) / 2.0;
	out->y = (vh - h) / 2.0;
	out->w = w;
	out->h = h;
}

/* One axis: the visible view pixels [*d0, *d1) and the source range [*s0, *s1). */
static bool visible_axis(double dest_pos, double dest_size, uint32_t src_size, uint32_t view_size,
	uint32_t *d0, uint32_t *d1, double *s0, double *s1)
{
	if(dest_size <= 0.0 || !src_size || !view_size)
		return false;
	const double lo = round(dest_pos), hi = round(dest_pos + dest_size);
	const double v0 = fmax(lo, 0.0), v1 = fmin(hi, (double)view_size);
	if(v1 <= v0)
		return false;
	*d0 = (uint32_t)v0;
	*d1 = (uint32_t)v1;
	/* An edge inside the view shows the whole source edge (the rounding moves it by less
	 * than a pixel). An edge that the view clips maps back into the source. */
	*s0 = v0 > lo ? (v0 - dest_pos) / dest_size * src_size : 0.0;
	*s1 = v1 < hi ? (v1 - dest_pos) / dest_size * src_size : (double)src_size;
	return *s1 > *s0;
}

bool chiaki_mtl_visible_part(const ChiakiMtlRect *dest, uint32_t src_w, uint32_t src_h,
	uint32_t view_w, uint32_t view_h, ChiakiMtlVisible *out)
{
	uint32_t x0, x1, y0, y1;
	double sx0, sx1, sy0, sy1;
	if(!visible_axis(dest->x, dest->w, src_w, view_w, &x0, &x1, &sx0, &sx1)
		|| !visible_axis(dest->y, dest->h, src_h, view_h, &y0, &y1, &sy0, &sy1))
		return false;
	out->dst_x = x0;
	out->dst_y = y0;
	out->dst_w = x1 - x0;
	out->dst_h = y1 - y0;
	out->src.x = sx0;
	out->src.y = sy0;
	out->src.w = sx1 - sx0;
	out->src.h = sy1 - sy0;
	return true;
}

void chiaki_mtl_quad_init(ChiakiMtlQuad *q, uint32_t dst_x, uint32_t dst_y, uint32_t dst_w, uint32_t dst_h,
	uint32_t target_w, uint32_t target_h, const ChiakiMtlRect *src, uint32_t src_w, uint32_t src_h)
{
	const double tw = target_w, th = target_h;
	q->dst[0] = (float)(dst_x / tw * 2.0 - 1.0);
	q->dst[1] = (float)(1.0 - dst_y / th * 2.0);
	q->dst[2] = (float)((dst_x + dst_w) / tw * 2.0 - 1.0);
	q->dst[3] = (float)(1.0 - (dst_y + dst_h) / th * 2.0);
	q->src[0] = (float)(src->x / src_w);
	q->src[1] = (float)(src->y / src_h);
	q->src[2] = (float)((src->x + src->w) / src_w);
	q->src[3] = (float)((src->y + src->h) / src_h);
}

ChiakiMtlScalePath chiaki_mtl_scale_path(const ChiakiMtlRenderParams *p, double src_w, double src_h,
	uint32_t dst_w, uint32_t dst_h)
{
	if(src_w <= 0.0 || src_h <= 0.0)
		return CHIAKI_MTL_SCALE_DIRECT;
	const double sx = dst_w / src_w, sy = dst_h / src_h;
	if(fabs(sx - 1.0) < 1e-3 && fabs(sy - 1.0) < 1e-3)
		return CHIAKI_MTL_SCALE_DIRECT;
	if(sx >= 1.0 - 1e-3 && sy >= 1.0 - 1e-3)
	{
		switch(p->upscaler)
		{
			case CHIAKI_MTL_UPSCALER_METALFX:
			case CHIAKI_MTL_UPSCALER_VT_SUPER_RESOLUTION: /* MetalFX after the super resolution */
				return CHIAKI_MTL_SCALE_METALFX;
			case CHIAKI_MTL_UPSCALER_LANCZOS:
				return CHIAKI_MTL_SCALE_LANCZOS;
			default:
				return CHIAKI_MTL_SCALE_DIRECT;
		}
	}
	return p->downscaler == CHIAKI_MTL_DOWNSCALER_LANCZOS ? CHIAKI_MTL_SCALE_LANCZOS : CHIAKI_MTL_SCALE_DIRECT;
}

float chiaki_mtl_sr_pick_factor(const float *factors, size_t count, uint32_t src_w, uint32_t src_h,
	double dest_w, double dest_h)
{
	if(!factors || !count || !src_w || !src_h)
		return 0.0f;
	const double need = fmax(dest_w / src_w, dest_h / src_h);
	if(need <= 1.0 + 1e-3)
		return 0.0f;
	float smallest_enough = 0.0f, largest = 0.0f;
	for(size_t i = 0; i < count; i++)
	{
		const float f = factors[i];
		/* whole-number factors only: at 1.5x (720p to 1080p) the picture is softer than with
		 * MetalFX Spatial; at 2x (540p) it is sharper (owner test, 2026-12-05) */
		if(f <= 1.0f || f != floorf(f))
			continue;
		if(f > largest)
			largest = f;
		/* the output may be up to one pixel short of dest by rounding */
		if(f * (double)src_w >= dest_w - 1.0 && f * (double)src_h >= dest_h - 1.0
			&& (smallest_enough == 0.0f || f < smallest_enough))
			smallest_enough = f;
	}
	return smallest_enough != 0.0f ? smallest_enough : largest;
}
