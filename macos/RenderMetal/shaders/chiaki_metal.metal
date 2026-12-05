// Shaders of the Metal renderer (macos/RenderMetal, task TSK-403).
//
// This file is self-contained: without the Metal Toolchain the renderer compiles it at run
// time (newLibraryWithSource). The uniform structs match src/metal_render_internal.h.
//
// - chiaki_mtl_quad_vertex: one quad (triangle strip, 4 vertices) from ChiakiMtlQuad.
// - chiaki_mtl_yuv_fragment: NV12 or P010 planes to R'G'B' (bilinear luma and chroma).
// - chiaki_mtl_copy_fragment: draws an RGB texture (the scaler output) 1:1.
// - chiaki_mtl_copy_linear_fragment: draws an RGB texture with bilinear sampling (the
//   debanded frame on the bilinear scale path).
//
// Post-processing (task TSK-405) runs in chiaki_mtl_yuv_fragment on the decoded planes, before any
// scaler: deband (chiaki_mtl_deband, below) when ChiakiMtlYuvConvert.deband is not zero, then
// the colour adjustment. The C side folds brightness, contrast, saturation, hue and
// temperature into the matrix rows; the shader only applies the gamma (chroma.z, 1 = off).

#include <metal_stdlib>
using namespace metal;

struct ChiakiMtlQuad
{
	float4 dst; // NDC x0, y0 (top), x1, y1
	float4 src; // texture coordinates u0, v0 (top), u1, v1
};

struct ChiakiMtlYuvConvert
{
	float4 row[3];
	float4 chroma;  // xy: offset of the chroma texture coordinate; z: 1 / gamma; w: random seed
	float4 deband;  // iterations, threshold, radius (texels), grain; all 0: no deband
	float4 neutral; // xyz: the Y, Cb, Cr values that get no grain
};

struct ChiakiMtlVertexOut
{
	float4 position [[position]];
	float2 uv;
};

vertex ChiakiMtlVertexOut chiaki_mtl_quad_vertex(uint vid [[vertex_id]],
	constant ChiakiMtlQuad &quad [[buffer(0)]])
{
	const float2 t = float2(float(vid & 1u), float(vid >> 1u));
	ChiakiMtlVertexOut out;
	out.position = float4(mix(quad.dst.xy, quad.dst.zw, t), 0.0, 1.0);
	out.uv = mix(quad.src.xy, quad.src.zw, t);
	return out;
}

static float3 chiaki_mtl_sample_yuv(texture2d<float> luma, texture2d<float> chroma, float2 uv, float2 cuv)
{
	constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
	return float3(luma.sample(s, uv).r, chroma.sample(s, cuv).rg);
}

// ------------------------------------------------------------------------------------------
// Deband
//
// The algorithm, its constants and the random number generator are those of libplacebo
// (src/shaders/sampling.c, pl_shader_deband; src/shaders.c, sh_prng; version 7.360).
// libplacebo is Copyright (C) the libplacebo authors (Niklas Haas et al.) and is licensed
// under the GNU Lesser General Public License, version 2.1 or later.
//
// For each iteration i: take four samples at a random distance (up to i * radius texels) and
// angle around the pixel, at quarter turns. If the pixel differs from their average by less
// than threshold / i, use the average. Then add grain, weaker near the neutral value.
// libplacebo runs this once per plane at the plane's own resolution. Here one pass debands
// both planes with the same random offsets, in texels of each plane.
// ------------------------------------------------------------------------------------------

// libplacebo's sh_prng: a PCG-style hash of the pixel position and the frame seed
static float3 chiaki_mtl_prng(thread uint3 &s)
{
	s = 1664525u * s + uint3(1013904223u);
	s.x += s.y * s.z;
	s.y += s.z * s.x;
	s.z += s.x * s.y;
	s ^= s >> 16u;
	s.x += s.y * s.z;
	s.y += s.z * s.x;
	s.z += s.x * s.y;
	return float3(s) * (1.0 / float(0xFFFFFFFFu));
}

static float3 chiaki_mtl_deband(texture2d<float> luma, texture2d<float> chroma, float2 uv, float2 frag,
	constant ChiakiMtlYuvConvert &conv)
{
	const float2 cuv = uv + conv.chroma.xy;
	const float2 lpt = 1.0 / float2(luma.get_width(), luma.get_height());
	const float2 cpt = 1.0 / float2(chroma.get_width(), chroma.get_height());
	uint3 state = uint3(uint2(frag), uint(conv.chroma.w));
	float3 res = chiaki_mtl_sample_yuv(luma, chroma, uv, cuv);

	const int iterations = int(conv.deband.x);
	for(int i = 1; i <= iterations; i++)
	{
		float2 d = chiaki_mtl_prng(state).xy * float2(float(i) * conv.deband.z, 2.0 * M_PI_F);
		d = d.x * float2(cos(d.y), sin(d.y));
		float3 avg = chiaki_mtl_sample_yuv(luma, chroma, uv + lpt * float2(+d.x, +d.y), cuv + cpt * float2(+d.x, +d.y));
		avg += chiaki_mtl_sample_yuv(luma, chroma, uv + lpt * float2(-d.x, +d.y), cuv + cpt * float2(-d.x, +d.y));
		avg += chiaki_mtl_sample_yuv(luma, chroma, uv + lpt * float2(-d.x, -d.y), cuv + cpt * float2(-d.x, -d.y));
		avg += chiaki_mtl_sample_yuv(luma, chroma, uv + lpt * float2(+d.x, -d.y), cuv + cpt * float2(+d.x, -d.y));
		avg *= 0.25;
		const float3 diff = abs(res - avg);
		res = select(avg, res, diff > float3(conv.deband.y / float(i)));
	}

	if(conv.deband.w > 0.0)
	{
		const float3 strength = min(abs(res - conv.neutral.xyz), float3(conv.deband.w));
		res += strength * (chiaki_mtl_prng(state) - float3(0.5));
	}
	return res;
}

fragment float4 chiaki_mtl_yuv_fragment(ChiakiMtlVertexOut in [[stage_in]],
	texture2d<float> luma [[texture(0)]],
	texture2d<float> chroma [[texture(1)]],
	constant ChiakiMtlYuvConvert &conv [[buffer(0)]])
{
	float3 yuv3;
	if(conv.deband.x > 0.0 || conv.deband.w > 0.0)
		yuv3 = chiaki_mtl_deband(luma, chroma, in.uv, in.position.xy, conv);
	else
		yuv3 = chiaki_mtl_sample_yuv(luma, chroma, in.uv, in.uv + conv.chroma.xy);
	const float4 yuv = float4(yuv3, 1.0);
	float3 rgb = float3(dot(conv.row[0], yuv), dot(conv.row[1], yuv), dot(conv.row[2], yuv));
	if(conv.chroma.z != 1.0)
		rgb = pow(max(rgb, float3(0.0)), float3(conv.chroma.z)); // libplacebo: pow(color, 1 / gamma)
	return float4(saturate(rgb), 1.0);
}

fragment float4 chiaki_mtl_copy_fragment(ChiakiMtlVertexOut in [[stage_in]],
	texture2d<float> tex [[texture(0)]])
{
	constexpr sampler s(coord::normalized, filter::nearest, address::clamp_to_edge);
	return float4(tex.sample(s, in.uv).rgb, 1.0);
}

fragment float4 chiaki_mtl_copy_linear_fragment(ChiakiMtlVertexOut in [[stage_in]],
	texture2d<float> tex [[texture(0)]])
{
	constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
	return float4(tex.sample(s, in.uv).rgb, 1.0);
}
