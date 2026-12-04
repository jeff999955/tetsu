// Shaders of the Metal renderer (macos/RenderMetal, task M).
//
// This file is self-contained: without the Metal Toolchain the renderer compiles it at run
// time (newLibraryWithSource). The uniform structs match src/metal_render_internal.h.
//
// - chiaki_mtl_quad_vertex: one quad (triangle strip, 4 vertices) from ChiakiMtlQuad.
// - chiaki_mtl_yuv_fragment: NV12 or P010 planes to R'G'B' (bilinear luma and chroma).
// - chiaki_mtl_copy_fragment: draws an RGB texture (the scaler output) 1:1.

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
	float4 chroma; // xy: offset of the chroma texture coordinate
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

fragment float4 chiaki_mtl_yuv_fragment(ChiakiMtlVertexOut in [[stage_in]],
	texture2d<float> luma [[texture(0)]],
	texture2d<float> chroma [[texture(1)]],
	constant ChiakiMtlYuvConvert &conv [[buffer(0)]])
{
	constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
	const float4 yuv = float4(luma.sample(s, in.uv).r, chroma.sample(s, in.uv + conv.chroma.xy).rg, 1.0);
	const float3 rgb = float3(dot(conv.row[0], yuv), dot(conv.row[1], yuv), dot(conv.row[2], yuv));
	return float4(saturate(rgb), 1.0);
}

fragment float4 chiaki_mtl_copy_fragment(ChiakiMtlVertexOut in [[stage_in]],
	texture2d<float> tex [[texture(0)]])
{
	constexpr sampler s(coord::normalized, filter::nearest, address::clamp_to_edge);
	return float4(tex.sample(s, in.uv).rgb, 1.0);
}
