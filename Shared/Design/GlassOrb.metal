#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// A glass ball seen up close: folded petals behind it are bent by the glass, each color a little
// differently, so the rim fringes like a real lens. The petals come from a grayscale render and are
// colored here, so the ball can take any theme.

// Unlike the built-in smoothstep, this accepts edges in either order.
static float ramp(float a, float b, float x) {
    float t = saturate((x - a) / (b - a));
    return t * t * (3.0 - 2.0 * t);
}

// Maps brightness onto shadow, the theme's color, its companion and near-white.
static float3 tone(float l, float3 deep, float3 main, float3 light) {
    float3 white = float3(1.0, 0.97, 0.95);
    if (l < 0.38) { return mix(deep, main, ramp(0.0, 0.38, l)); }
    if (l < 0.8) { return mix(main, light, ramp(0.38, 0.8, l)); }
    return mix(light, white, ramp(0.8, 1.0, l));
}

[[ stitchable ]] half4 glassOrb(
    float2 position, half4 current, float2 size, float radius, texture2d<half> petals, float time, float turn, float level,
    half4 mainColor, half4 sideColor, half4 pageColor, float isDark
) {
    float2 p = (position - size * 0.5) / radius;
    // A voice pushes the surface out in slow swells, like liquid. Time runs evenly and the voice only sets
    // how far they reach, so a sudden sound never makes them jump.
    float around = atan2(p.y, p.x);
    float swell = 0.5 * sin(around * 2.0 + time * 1.3) + 0.32 * sin(around * 3.0 - time * 1.9) + 0.18 * sin(around * 5.0 + time * 2.6);
    p /= 1.0 + level * 0.036 * swell;
    float r = length(p);
    float coverage = 1.0 - ramp(1.0 - 1.5 / radius, 1.0, r);
    if (coverage <= 0.0) { return half4(0.0); }

    float3 main = float3(mainColor.rgb), page = float3(pageColor.rgb);
    float3 light = mix(float3(sideColor.rgb), float3(1.0), 0.15);
    float3 deep = mix(main * 0.35, float3(0.08, 0.1, 0.22), 0.55);

    float z = sqrt(max(1.0 - r * r, 0.0));
    float3 normal = normalize(float3(p, z));
    float3 view = float3(0.0, 0.0, -1.0);

    constexpr sampler mirrored(address::mirrored_repeat, filter::linear);
    float2x2 spin = float2x2(cos(turn), sin(turn), -sin(turn), cos(turn));
    float zoom = 1.1 - level * 0.12;
    float3 bent = float3(0.0);
    float etas[3] = { 1.0 / 1.415, 1.0 / 1.43, 1.0 / 1.445 };
    for (int c = 0; c < 3; c++) {
        float3 ray = refract(view, normal, etas[c]);
        float depth = max(-2.0 * dot(normal, ray), 0.0);
        float3 exit = normal + ray * depth;
        float2 uv = spin * (exit.xy * 0.55 + ray.xy * 0.8) * zoom + 0.5 + float2(time * 0.004, 0.0);
        float l = pow(float(petals.sample(mirrored, uv).r), 2.7);
        bent[c] = tone(l, deep, main, light)[c];
    }
    // The louder the voice, the more light comes from inside.
    float3 color = bent + light * level * 0.22 * exp(-r * r * 2.2);

    // Light travels further through the glass near its edge, so the inside darkens there.
    color *= 1.0 - 0.35 * pow(ramp(0.55, 1.0, r), 1.5);

    // Reflections of the room: a bright ceiling at grazing angles and a window up and to the left.
    float3 bounce = view - 2.0 * dot(normal, view) * normal;
    float3 room = mix(page * (0.9 + 0.2 * isDark), float3(1.0), ramp(0.0, -0.85, bounce.y));
    float fresnel = 0.04 + 0.96 * pow(1.0 - z, 5.0);
    color = mix(color, room, fresnel * 0.7);
    float behind = bounce.z < 0.0 ? 1.0 : 0.0;
    float window = ramp(-0.8, -0.72, bounce.x) * ramp(-0.26, -0.34, bounce.x) * ramp(-0.94, -0.86, bounce.y) * ramp(-0.48, -0.56, bounce.y);
    color = mix(color, float3(1.0), window * 0.55 * behind);
    color += exp(-(pow((p.x + 0.32) / 0.35, 2.0) + pow((p.y + 0.42) / 0.25, 2.0))) * 0.05;

    // A hairline of light where the glass ends.
    color = mix(color, float3(1.0), exp(-pow((r - 0.99) / 0.008, 2.0)) * 0.5);

    return half4(half3(saturate(color)) * half(coverage), half(coverage));
}
