#include <metal_stdlib>
using namespace metal;

vertex float4 cover(uint id [[vertex_id]]) {
    // One triangle that covers the whole target.
    return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
}

/// Each tile comes from the textures of the format it was last sent in: `formats` has one number of
/// docs/PROTOCOL.md per tile, 0 for full color.
fragment float4 pixel(float4 position [[position]],
                      texture2d<float> color [[texture(0)]],
                      texture2d<float> luma [[texture(1)]],
                      texture2d<float> chroma [[texture(2)]],
                      texture2d<uint> formats [[texture(3)]],
                      constant float3x3 &toRGB [[buffer(0)]]) {
    const uint tileSize = 64;
    uint2 at = uint2(position.xy), tile = at / tileSize;
    if (formats.read(tile).r == 0) return float4(color.read(at).rgb, 1);

    // A chroma sample lies on the left one of its two columns, and in the middle between its two rows.
    // In this texture, the middle of sample n is at n + 0.5.
    float2 place = float2(float(at.x) / 2 + 0.5, (float(at.y) + 0.5) / 2);
    // The tile next to it can be in the other format, and then its chroma here is old.
    float2 first = float2(tile * tileSize / 2) + 0.5, last = first + tileSize / 2 - 1;
    constexpr sampler smooth(coord::pixel, filter::linear, address::clamp_to_edge);
    float2 cbcr = chroma.sample(smooth, clamp(place, first, last)).rg;
    float3 rgb = toRGB * float3(luma.read(at).r, cbcr - 128.0 / 255);
    return float4(saturate(rgb), 1);
}
