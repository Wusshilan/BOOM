#include <metal_stdlib>
using namespace metal;

// All engraving distances are in points on the 400 × 238 card.
static float engraving(float distance, float pitch, float count) {
    float stripe = distance / pitch;
    float edge = abs(stripe - round(stripe)) * pitch;
    float mask = smoothstep(-0.6, 0.0, stripe) * (1.0 - smoothstep(count - 1.0, count, stripe));
    return mask * (1.0 - smoothstep(0.28, 0.98, edge));
}

static float3 prism(float phase) {
    return 0.53 + 0.47 * cos(phase + float3(0.0, 4.19, 2.09));
}

static float grain(float2 cell) {
    float3 value = fract(cell.xyx * float3(0.1031, 0.1030, 0.0973));
    value += dot(value, value.yzx + 33.33);
    return fract((value.x + value.y) * value.z);
}

// The projecting tabs of each folded sheet are picked out in metallic ink.
static float stack(float2 p) {
    float x = abs(p.x);
    float ledge = 7.0 * smoothstep(7.8, 8.8, x) * (1.0 - smoothstep(17.4, 18.4, x));
    float fold = x * 0.51 + ledge;
    float front = p.y + fold;
    float back = p.y + 31.0 - fold;
    float side = 1.0 - smoothstep(26.5, 27.5, x);
    float top = smoothstep(-0.8, 0.5, back) * (1.0 - smoothstep(-0.5, 0.6, front));
    float rim = 1.0 - smoothstep(0.18, 1.25, abs(back));
    float groove = engraving(front, 3.3, 14.0);
    float facet = smoothstep(-0.5, 0.5, p.x) * 0.22 + ledge * 0.025;
    float spine = 1.0 - smoothstep(0.0, 1.5, x);
    float wall = smoothstep(-0.4, 0.4, front) * (1.0 - smoothstep(40.0, 44.0, front));
    float plating = 0.20 + 0.65 * smoothstep(7.0, 27.0, p.x) + 0.20 * cos(x * 0.23);
    return side * saturate(top * plating + rim + groove * 0.91 + (spine + facet) * wall);
}

static float stacks(float2 p) {
    float first = stack(p - float2(3, 20));
    float second = stack(p - float2(50, -2));
    float third = stack(p - float2(91, 18));
    float fourth = stack(p - float2(132, 40));
    float fifth = stack(p - float2(186, 25));
    float sixth = stack(p - float2(232, 18));
    return max(max(max(first, second), max(third, fourth)), max(fifth, sixth));
}

static float glint(float2 p, float radius) {
    float2 q = sqrt(abs(p) / radius);
    return 1.0 - smoothstep(0.95, 1.05, q.x + q.y);
}

[[ stitchable ]] half4 identityFoil(float2 position, half4 ink, float4 bounds,
                                    float2 light, float intensity, float dark) {
    float2 uv = (position - bounds.xy) / bounds.zw;
    float2 p = uv * float2(400, 238);
    float2 delta = (uv - 0.5 - light * 0.5) * float2(1.68, 1.0);
    float spot = exp(-8.2 * dot(delta, delta)) * intensity;
    float angle = dot(light, float2(3.8, -2.6));
    float phase = dot(uv, float2(5.3, 3.1)) + angle;
    float3 sheen = prism(phase + 0.8 * sin(uv.y * 7.0 - light.x));
    float3 flash = prism(phase * 2.7 + uv.x * 5.0 - angle);
    float foil = saturate(spot * 1.3 + 0.08 * intensity);

    // A cool opaline stock, with a pale oval overprint behind the portrait.
    float3 base = mix(float3(0.77, 0.90, 0.925), float3(0.71, 0.94, 0.98), uv.y);
    float2 face = (p - float2(102, 124)) / float2(110, 53);
    float ring = length(float2(face.x, face.y + 0.28 * face.x));
    float3 color = mix(base, float3(0.93, 0.966, 1.0), exp(-0.9 * dot(face, face)));
    color += (sheen - 0.5) * (0.05 + 0.20 * spot);
    color += 0.055 * sin(phase * 0.91 - 2.4) * float3(0.5, 0.45, 0.36);
    color = mix(color, float3(0.97, 0.86, 0.79), 0.21 * smoothstep(0.76, 0.78, ring)
                * (1.0 - smoothstep(1.04, 1.07, ring)));
    color -= float3(0.01, 0.11, 0.02) * engraving((ring - 1.05) * 63.0, 1.3, 2.0);
    float warp = sin(p.y * 0.095 + 0.6 * sin(p.x * 0.062));
    color += 0.012 * sin((p.x + 4.2 * warp) * 3.1 + sin(p.y * 0.44));

    // Alternating etched and polished strips where the three ribbons cross.
    float left = 145.0 - p.x - abs(p.y - 24.0) * 1.76;
    float right = p.x - 264.0 - abs(p.y - 166.0) * 1.59;
    float ribbon = 1.66 * abs(p.y - 46.0) - (p.x - 153.0);
    float rose = engraving(-ribbon, 6.8, 10.0) * (1.0 - smoothstep(124.0, 129.0, p.y));
    float returnBand = engraving(442.0 - 1.66 * (p.y - 70.0) - p.x, 6.8, 10.0);
    rose = max(rose, returnBand * smoothstep(138.0, 145.0, p.y));
    float weave = smoothstep(-1.0, 12.0, -ribbon) * (1.0 - smoothstep(57.0, 63.0, -ribbon));
    color = mix(color, float3(0.51, 0.71, 0.90), weave * 0.37);
    color = mix(color, mix(float3(0.93, 0.47, 0.63), flash, foil), rose * 0.68);

    float bottom = stacks(p - float2(1, 205));
    float upper = max(stack(p - float2(253, -7)), stack(p - float2(300, 2)));
    upper = max(upper, max(stack(p - float2(337, 21)), stack(p - float2(378, 69))));
    float blocks = max(bottom, upper);
    // Thin the printed foil beneath the lettering without moving the reflected light.
    float title = (1.0 - smoothstep(48.0, 64.0, abs(p.x - 229.0))) *
                  (1.0 - smoothstep(4.0, 13.0, abs(p.y - 30.0)));
    float role = (1.0 - smoothstep(59.0, 70.0, abs(p.x - 237.0))) *
                 (1.0 - smoothstep(5.0, 14.0, abs(p.y - 149.0)));
    blocks *= 1.0 - 0.72 * title;
    float3 mint = mix(float3(0.0, 0.76, 0.56), float3(0.01, 0.82, 0.86), uv.y);
    color = mix(color, mix(mint, flash.gbr, foil), blocks * 0.94);
    float panel = max(left, right);
    float line = engraving(panel, 6.7, 26.0);
    float bevel = engraving(panel + 1.15, 6.7, 26.0);
    float3 plate = mix(float3(0.56, 0.76, 0.94), float3(0.51, 0.54, 0.86), uv.y * uv.x);
    float shadow = exp(-abs(panel) * 0.118);
    color -= float3(0.1, 0.115, 0.04) * shadow;
    color = mix(color, plate, smoothstep(-0.7, 0.7, panel) * 0.69);
    color = mix(color, mix(float3(0.20, 0.32, 0.63), flash, foil), line * 0.64 * (1.0 - 0.74 * role));
    color += bevel * float3(0.035, 0.036, 0.04);
    float stripe = engraving(p.x - 23.0, 1.9, 4.0) * step(25.0, p.y) * step(p.y, 213.0);
    color = mix(color, mix(float3(0.99, 0.56, 0.40), flash.gbr, foil), stripe * 0.85);
    float2 stamp = p - float2(361, 199);
    float stars = max(glint(stamp, 21.0), glint(stamp - float2(14, -15), 7.0));
    color = mix(color, float3(1.0), stars * 0.95);

    // The foil and flecks are fixed to the card. Only the light moves.
    color = mix(color, color * float3(0.59, 0.76, 0.91), dark);
    float sweep = delta.x + 0.54 * delta.y;
    float gleam = exp(-75.0 * sweep * sweep);
    float rim = min(min(p.x, 400.0 - p.x), min(p.y, 238.0 - p.y));
    float baseGlare = exp(-7.0 * distance(uv, float2(0.90, 0.06))) +
                      exp(-8.0 * distance(uv, float2(0.14, 1.04)));
    color += baseGlare * float3(0.32, 0.16, 0.075) * (1.0 - dark * 0.75);
    color += (gleam * intensity * 0.17 + 0.12 * exp(-0.9 * rim)) * mix(float3(1), sheen, 0.54);
    float speck = grain(floor(p * 1.45));
    float dust = grain(floor(p * 0.75));
    float fiber = grain(floor(p * float2(0.35, 4.0)));
    color += (speck - 0.5) * 0.054 + (fiber - 0.5) * 0.022;
    color -= 0.28 * smoothstep(0.993, 1.0, dust) * speck;
    color += smoothstep(0.967, 1.0, speck) * (0.12 + spot * 0.8);
    return half4(half3(saturate(color)), 1.0h) * ink.a;
}
