#include <metal_stdlib>
#include <SwiftUI/SwiftUI.h>
using namespace metal;

constant int bayer[64] = {
     0, 32,  8, 40,  2, 34, 10, 42,
    48, 16, 56, 24, 50, 18, 58, 26,
    12, 44,  4, 36, 14, 46,  6, 38,
    60, 28, 52, 20, 62, 30, 54, 22,
     3, 35, 11, 43,  1, 33,  9, 41,
    51, 19, 59, 27, 49, 17, 57, 25,
    15, 47,  7, 39, 13, 45,  5, 37,
    63, 31, 55, 23, 61, 29, 53, 21
};

[[ stitchable ]] half4 dissolve(float2 position, half4 color, float progress, float cell) {
    int2 p = abs(int2(floor(position / cell))) % 8;
    float threshold = (bayer[p.y * 8 + p.x] + 0.5) / 64.0;
    return progress > threshold ? color : half4(0.0h);
}

[[ stitchable ]] half4 ditherGradient(float2 position, half4 color, float cell, float strength) {
    int2 p = abs(int2(floor(position / cell))) % 8;
    float threshold = (bayer[p.y * 8 + p.x] + 0.5) / 64.0;
    if (color.a <= threshold) {
        return half4(0.0h);
    }
    half3 tint = color.rgb / max(color.a, 0.001h);
    return half4(tint * half(strength), half(strength));
}
