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

/// Bicubic (Catmull-Rom), which keeps text sharper than linear filtering. `placing` holds where the picture begins in the
/// target, and how many of its pixels one pixel of the target stands for.
fragment float4 scaled(float4 position [[position]],
                       texture2d<float> picture [[texture(0)]],
                       constant float4 &placing [[buffer(0)]]) {
    constexpr sampler smooth(coord::pixel, filter::linear, address::clamp_to_edge);
    float2 at = (position.xy - placing.xy) * placing.zw;
    // Of the 4 x 4 pixels around `at`, the second one in each direction.
    float2 second = floor(at - 0.5) + 0.5, f = at - second;
    float2 w0 = f * (-0.5 + f * (1 - 0.5 * f));
    float2 w1 = 1 + f * f * (-2.5 + 1.5 * f);
    float2 w2 = f * (0.5 + f * (2 - 1.5 * f));
    float2 w3 = f * f * (-0.5 + 0.5 * f);
    // One linear sample between the two in the middle stands for both, so 9 samples do instead of 16.
    float2 middle = w1 + w2;
    float2 places[3] = { second - 1, second + w2 / middle, second + 2 };
    float2 weights[3] = { w0, middle, w3 };
    float3 color = 0;
    for (int row = 0; row < 3; row++) {
        for (int column = 0; column < 3; column++) {
            color += picture.sample(smooth, float2(places[column].x, places[row].y)).rgb * weights[column].x * weights[row].y;
        }
    }
    return float4(saturate(color), 1);
}
