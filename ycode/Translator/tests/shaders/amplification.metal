// Ycode translator tests (ours): Metal vertex amplification. amp_draw_vs
// and amp_draw_fs are drawn by tests/gpu (render test draw_amp) without
// setVertexAmplificationCount:, so [[amplification_count]] is 1 and
// [[amplification_id]] 0 on Metal; the Vulkan side gets the same values
// from specialization constant 5 (default 1) and ViewIndex (0 without
// multiview). The others are translated and validated.
#include <metal_stdlib>
using namespace metal;

struct VIn {
    float2 pos   [[attribute(0)]];
    half4  color [[attribute(1)]];
};

struct Xform {
    float2 scale;
    float2 offset;
};

struct AmpOut {
    float4 position [[position]];
    float2 uv;
    half4  color;
};

// The layout of draw_vs (render.metal), scaled by the count and moved by
// the id: a wrong count or id moves or shrinks the quad.
vertex AmpOut amp_draw_vs(VIn in [[stage_in]], constant Xform &x [[buffer(1)]],
                          uint ampId [[amplification_id]], uint ampCount [[amplification_count]])
{
    AmpOut o;
    float2 p = in.pos * x.scale * float(ampCount) + x.offset + float2(float(ampId) * 0.5f, 0.0f);
    o.position = float4(p, 0.0f, 1.0f);
    o.uv = float2(p.x * 0.5f + 0.5f, 0.5f - p.y * 0.5f);
    o.color = in.color;
    return o;
}

// Green is halved for each view of the count; blue is the id.
fragment half4 amp_draw_fs(AmpOut in [[stage_in]], texture2d<half> tex [[texture(0)]], sampler smp [[sampler(0)]],
                           uint ampId [[amplification_id]], ushort ampCount [[amplification_count]])
{
    half4 c = tex.sample(smp, in.uv) * in.color;
    return half4(c.r, c.g / half(ampCount + 1), half(ampId), c.a);
}

// Per-view matrices indexed by the id (the stereo form of a renderer).
struct Views { float4x4 viewProj[2]; };

vertex float4 amp_views_vs(VIn in [[stage_in]], constant Views &v [[buffer(1)]],
                           ushort ampId [[amplification_id]], ushort ampCount [[amplification_count]])
{
    return v.viewProj[min(uint(ampId), uint(ampCount) - 1u)] * float4(in.pos, 0.0f, 1.0f);
}
